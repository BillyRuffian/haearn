import XCTest

final class WorkoutFlowTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testNativeSetSheetSurvivesBackgrounding() {
        let app = launch()
        submitPassword(app, email: "system@example.com")
        verify(app, code: "31415926")
        openActiveWorkout(app)
        openExercise(app)
        tapWhenReady(app.buttons["log-set"])
        let setEditor = app.navigationBars["Log set"]
        XCTAssertTrue(setEditor.waitForExistence(timeout: 8))
        let weight = app.textFields["set-weight"]
        XCTAssertTrue(weight.exists)
        replaceText(in: weight, with: "42.5")
        attachScreenshot(app, named: "Set editor before backgrounding")

        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 15), .completed)

        app.activate()
        XCTAssertTrue(setEditor.waitForExistence(timeout: 8))
        XCTAssertEqual(weight.value as? String, "42.5")
    }

    @MainActor
    func testNativeSignInRejectsIncorrectCodeAndRestoresSession() throws {
        let app = launch()
        submitPassword(app, email: "two@example.com")
        verify(app, code: "00000000")
        let alert = app.alerts["Haearn"]
        XCTAssertTrue(alert.staticTexts["That sign-in code is incorrect or expired."].waitForExistence(timeout: 8))
        alert.buttons["OK"].tap()

        let code = app.textFields["verification-code"]
        XCTAssertNotEqual(code.value as? String, "00000000")
        verify(app, code: "31415926")
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 20))

        app.terminate()
        app.launchArguments = []
        app.launch()
        XCTAssertTrue(app.navigationBars["Workouts"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Account"].tap()
        app.buttons["Preferences"].tap()
        let name = app.textFields["preferences-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        let keepAwake = app.switches["keep-workout-screen-awake"]
        XCTAssertTrue(keepAwake.waitForExistence(timeout: 8))
        let switchControl = keepAwake.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        XCTAssertEqual(keepAwake.value as? String, "0")
        switchControl.tap()
        XCTAssertEqual(keepAwake.value as? String, "1")
        let updatedName = try XCTUnwrap(name.value as? String) + " Native"
        name.tap()
        name.typeText(" Native")
        app.navigationBars["Preferences"].buttons["Save"].tap()
        app.navigationBars["Preferences"].buttons["Account"].tap()
        app.buttons["Preferences"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, updatedName)
        XCTAssertEqual(keepAwake.value as? String, "1")
        switchControl.tap()
        XCTAssertEqual(keepAwake.value as? String, "0")
        app.navigationBars["Preferences"].buttons["Account"].tap()
        checkAccountSecurityAndLibrary(app)
        checkBodyMetrics(app)
        checkProgressPhotos(app)
        app.tabBars.buttons["Account"].tap()
        app.buttons["Sign out"].tap()
        XCTAssertTrue(app.textFields["email"].waitForExistence(timeout: 10))
        attachScreenshot(app, named: "Native sign-in")
    }

    @MainActor
    func testNativeCannotDeleteExerciseUsedByTemplate() {
        let app = launch()
        submitPassword(app, email: "exercise-removal@example.com")
        verify(app, code: "31415926")
        tapWhenReady(app.tabBars.buttons["Account"])
        tapWhenReady(app.buttons["Training library"])
        tapWhenReady(app.buttons["Exercise library"])
        let search = app.searchFields.firstMatch
        tapWhenReady(search)
        search.typeText("Protected Press")
        let exercise = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "library-exercise-"))
            .matching(NSPredicate(format: "label CONTAINS %@", "Protected Press")).firstMatch
        tapWhenReady(exercise)
        tapWhenReady(app.navigationBars["Protected Press"].buttons["Edit"])
        let editor = app.navigationBars["Exercise details"]
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        let remove = app.buttons["Delete exercise"]
        for _ in 0..<3 where !remove.isHittable { app.swipeUp() }
        tapWhenReady(remove)
        let confirm = app.alerts["Delete exercise and its workout sets?"]
        tapWhenReady(confirm.buttons["Delete"])
        let warning = app.staticTexts["exercise-removal-message"]
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertEqual(warning.label,
                       "A workout template still references this exercise. Update the template before deleting the exercise.")
        XCTAssertTrue(editor.exists)
        XCTAssertEqual(app.textFields["library-exercise-name"].value as? String, "Protected Press")
    }

    @MainActor
    func testNativeCanCreateGymWhileStartingWorkout() {
        let app = launch()
        submitPassword(app, email: "two@example.com")
        verify(app, code: "31415926")

        tapWhenReady(app.buttons["Start workout"])
        let picker = app.navigationBars["Choose gym"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        app.buttons["New gym"].tap()

        let editor = app.navigationBars["New gym"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        let save = editor.buttons["Save"]
        XCTAssertFalse(save.isEnabled)
        let name = app.textFields["Name"]
        name.tap()
        name.typeText("Harbour Training")
        save.tap()

        let gym = app.buttons["Harbour Training"]
        XCTAssertTrue(gym.waitForExistence(timeout: 8))
        gym.tap()
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Harbour Training"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["workout-status"].exists)

        tapWhenReady(app.buttons["Add exercise"])
        let exercisePicker = app.navigationBars["Choose exercise"]
        XCTAssertTrue(exercisePicker.waitForExistence(timeout: 8))
        tapWhenReady(app.buttons["workout-new-exercise"])
        let exerciseEditor = app.navigationBars["New exercise"]
        XCTAssertTrue(exerciseEditor.waitForExistence(timeout: 8))
        replaceText(in: app.textFields["library-exercise-name"], with: "Harbour Press")
        tapWhenReady(exerciseEditor.buttons["Save"])
        XCTAssertTrue(exerciseEditor.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Harbour Press"].waitForExistence(timeout: 8))

        tapWhenReady(app.buttons["workout-new-equipment"])
        let equipmentEditor = app.navigationBars["New equipment"]
        XCTAssertTrue(equipmentEditor.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Harbour Training"].exists)
        replaceText(in: app.textFields["machine-name"], with: "Harbour Rack")
        tapWhenReady(equipmentEditor.buttons["Save"])
        XCTAssertTrue(equipmentEditor.waitForNonExistence(timeout: 8))
        tapWhenReady(exercisePicker.buttons["Add to workout"])
        XCTAssertTrue(exercisePicker.waitForNonExistence(timeout: 8))
        let entry = app.buttons.matching(identifier: "workout-exercise")
            .matching(NSPredicate(format: "label CONTAINS %@", "Harbour Press")).firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertTrue(entry.label.contains("Harbour Rack"))
    }

    @MainActor
    func testNativeCoachingRefreshesLiveAndPreservesHistoricalSelection() async throws {
        let scenario = try XCTUnwrap(ProcessInfo.processInfo.environment["HAEARN_LIVE_COACHING"])
        let fixture = try JSONDecoder().decode(LiveCoachingFixture.self, from: Data(scenario.utf8))
        let prepare = try coachingRequest("prepare_coaching", fixture: fixture)
        let (_, response) = try await URLSession.shared.data(for: prepare)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 204)
        let app = launch()
        submitPassword(app, email: "coaching@example.com")
        verify(app, code: "31415926")
        tapWhenReady(app.buttons["recent-workout-\(fixture.workoutID)"])
        let coaching = app.buttons["Workout coaching"]
        let queuedStatus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Queued"), object: coaching)
        XCTAssertEqual(XCTWaiter.wait(for: [queuedStatus], timeout: 12), .completed)
        tapWhenReady(coaching)
        XCTAssertTrue(app.staticTexts["Review queued"].waitForExistence(timeout: 20))

        let failedID = try await publishCoaching(fixture, failPending: true)
        XCTAssertTrue(app.staticTexts["Coaching is unavailable right now. Try again later."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Your workout is saved."].exists)
        XCTAssertFalse(app.staticTexts["credit_balance_exhausted"].exists)
        tapWhenReady(app.buttons["Retry coaching"])
        XCTAssertTrue(app.staticTexts["Review queued"].waitForExistence(timeout: 10))
        let retryID = try await publishCoaching(fixture)
        XCTAssertNotEqual(failedID, retryID)
        XCTAssertTrue(app.staticTexts["Live coaching review 1"].waitForExistence(timeout: 10))
        app.buttons["coaching-version-\(fixture.previousReviewID)"].tap()
        let historical = app.staticTexts["An earlier coaching review"]
        XCTAssertTrue(historical.waitForExistence(timeout: 8))

        let secondID = try await publishCoaching(fixture)
        XCTAssertTrue(app.buttons["coaching-version-\(secondID)"].waitForExistence(timeout: 10))
        XCTAssertTrue(historical.exists)
        app.buttons["Latest review"].tap()
        XCTAssertTrue(app.staticTexts["Live coaching review 2"].waitForExistence(timeout: 8))

        XCUIDevice.shared.press(.home)
        let backgrounded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            app.state == .runningBackground || app.state == .runningBackgroundSuspended
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [backgrounded], timeout: 15), .completed)
        _ = try await publishCoaching(fixture)
        app.activate()
        XCTAssertTrue(app.staticTexts["Live coaching review 3"].waitForExistence(timeout: 30))
        app.navigationBars["Workout coaching"].buttons["Workout"].tap()
        let readyStatus = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Ready"), object: coaching)
        XCTAssertEqual(XCTWaiter.wait(for: [readyStatus], timeout: 12), .completed)
    }

    private struct LiveCoachingFixture: Decodable {
        let workoutID: Int
        let previousReviewID: Int
        let secret: String

        enum CodingKeys: String, CodingKey {
            case workoutID = "workout_id"
            case previousReviewID = "previous_review_id"
            case secret
        }
    }

    private func coachingRequest(_ action: String, fixture: LiveCoachingFixture) throws -> URLRequest {
        let port = try XCTUnwrap(ProcessInfo.processInfo.environment["HAEARN_FIXTURE_PORT"])
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/__haearn_fixture__/\(action)"))
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(fixture.secret)", forHTTPHeaderField: "Authorization")
        return request
    }

    @MainActor
    private func publishCoaching(_ fixture: LiveCoachingFixture, failPending: Bool = false) async throws -> Int {
        struct Published: Decodable { let id: Int }
        let request = try coachingRequest(failPending ? "fail_coaching" : "publish_coaching", fixture: fixture)
        for _ in 0..<100 {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            if status == 200 { return try JSONDecoder().decode(Published.self, from: data).id }
            guard status == 409 else { throw URLError(.badServerResponse) }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("The coaching socket never confirmed its subscription and caught up.")
        throw URLError(.timedOut)
    }

    @MainActor
    func testNativeWorkoutCalendarOpensAnActiveDay() {
        let app = launch()
        submitPassword(app, email: "editor@example.com")
        verify(app, code: "31415926")
        tapWhenReady(app.buttons["Workout history and calendar"])
        tapWhenReady(app.buttons["workout-calendar"])
        let calendar = app.navigationBars["Workout calendar"]
        XCTAssertTrue(calendar.waitForExistence(timeout: 8))

        let heading = app.staticTexts["workout-calendar-month"]
        XCTAssertTrue(heading.waitForExistence(timeout: 8))
        let currentMonth = heading.label
        app.buttons["Previous month"].tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label != %@", currentMonth), object: heading
        )], timeout: 10) == .completed)
        app.buttons["Next month"].tap()
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label == %@", currentMonth), object: heading
        )], timeout: 10) == .completed)

        let today = app.buttons["workout-calendar-today"]
        for _ in 0..<3 where !today.isHittable { app.swipeUp() }
        XCTAssertTrue(today.exists)
        let selectedDate = today.label
        attachScreenshot(app, named: "Native workout calendar")
        tapWhenReady(today)
        XCTAssertTrue(app.navigationBars[selectedDate].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Sets"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Volume"].exists)
        let workout = app.buttons.matching(identifier: "workout-history-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "In progress")).firstMatch
        tapWhenReady(workout)
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testNativeGymAndEquipmentRemovalPreservesReferences() {
        let app = launch()
        submitPassword(app, email: "library-editor@example.com")
        verify(app, code: "31415926")
        tapWhenReady(app.buttons["Start workout"])
        let picker = app.navigationBars["Choose gym"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        let defaultGym = app.buttons["workout-default-gym"]
        XCTAssertTrue(defaultGym.waitForExistence(timeout: 8))
        XCTAssertEqual(defaultGym.label, "Spare Test Gym")
        let alternative = app.buttons["History Gym"]
        XCTAssertTrue(alternative.exists)
        XCTAssertLessThan(defaultGym.frame.minY, alternative.frame.minY)
        picker.buttons["Cancel"].tap()
        tapWhenReady(app.tabBars.buttons["Account"])
        tapWhenReady(app.buttons["Training library"])
        tapWhenReady(app.buttons["Gyms and equipment"])
        let spareGym = app.staticTexts["Spare Test Gym"]
        tapWhenReady(spareGym)
        tapWhenReady(app.buttons["Delete gym"])
        tapWhenReady(app.alerts["Delete this gym?"].buttons["Delete"])
        XCTAssertTrue(app.navigationBars["Gyms"].waitForExistence(timeout: 10))
        XCTAssertTrue(spareGym.waitForNonExistence(timeout: 10))

        tapWhenReady(app.staticTexts["History Gym"])
        tapWhenReady(app.buttons["Delete gym"])
        tapWhenReady(app.alerts["Delete this gym?"].buttons["Delete"])
        let gymWarning = app.staticTexts["gym-removal-message"]
        XCTAssertTrue(gymWarning.waitForExistence(timeout: 8))
        XCTAssertEqual(gymWarning.label, "This gym or its equipment is used in workout history.")
        XCTAssertTrue(app.buttons["Make default gym"].exists)

        let setup = app.staticTexts["Seat 4 · Pin 0 · Handle Rope"]
        XCTAssertTrue(setup.waitForExistence(timeout: 8))
        tapWhenReady(app.staticTexts["Template Cable"])
        let seat = app.textFields["machine-seat"]
        XCTAssertTrue(seat.waitForExistence(timeout: 8))
        XCTAssertEqual(seat.value as? String, "4")
        XCTAssertEqual(app.textFields["machine-pin"].value as? String, "0")
        XCTAssertEqual(app.textFields["machine-handle"].value as? String, "Rope")
        let deleteEquipment = app.buttons["Delete equipment"]
        for _ in 0..<3 where !deleteEquipment.isHittable { app.swipeUp() }
        tapWhenReady(deleteEquipment)
        tapWhenReady(app.alerts["Delete this equipment?"].buttons["Delete"])
        let equipmentWarning = app.staticTexts["equipment-removal-message"]
        XCTAssertTrue(equipmentWarning.waitForExistence(timeout: 8))
        XCTAssertEqual(equipmentWarning.label,
                       "A workout template still uses this equipment. Update the template before deleting it.")
        XCTAssertTrue(app.navigationBars["Equipment details"].exists)

        app.navigationBars["Equipment details"].buttons["Cancel"].tap()
        tapWhenReady(app.tabBars.buttons["Workouts"])
        tapWhenReady(app.buttons["Start workout"])
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        XCTAssertFalse(defaultGym.exists)
        tapWhenReady(alternative)
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["History Gym"].exists)
    }

    @MainActor
    func testNativeDashboardLinksTodaysProgramAndShowsMonthlyRecords() {
        let app = launch()
        submitPassword(app, email: "prescription@example.com")
        verify(app, code: "31415926")
        tapWhenReady(app.buttons["Training dashboard"])

        let today = app.buttons["dashboard-today-session"]
        XCTAssertTrue(today.waitForExistence(timeout: 10))
        XCTAssertTrue(today.label.contains("Cable program"))
        XCTAssertTrue(today.label.contains("Cable strength"))
        XCTAssertTrue(today.label.contains("1 prescribed exercise"))
        tapWhenReady(today)
        let agenda = app.navigationBars["Today’s session"]
        XCTAssertTrue(agenda.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Program Row"].waitForExistence(timeout: 8))
        tapWhenReady(agenda.buttons["Training dashboard"])

        let records = app.descendants(matching: .any).matching(identifier: "dashboard-monthly-records").firstMatch
        for _ in 0..<6 where !records.isHittable { app.swipeUp() }
        XCTAssertTrue(records.exists)
        XCTAssertEqual(records.value as? String, "2")
    }

    @MainActor
    func testNativeExerciseEditingPreservesLoggedSets() {
        let app = launch()
        submitPassword(app, email: "editor@example.com")
        verify(app, code: "31415926")
        openActiveWorkout(app)
        let editTimes = app.buttons["Edit workout times"]
        if !editTimes.isHittable { app.swipeUp() }
        tapWhenReady(editTimes)
        let timesEditor = app.navigationBars["Workout times"]
        XCTAssertTrue(timesEditor.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "workout-start-time").firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "workout-end-time").firstMatch.exists)
        timesEditor.buttons["Save"].tap()
        XCTAssertTrue(timesEditor.waitForNonExistence(timeout: 8))
        app.buttons["Edit exercises"].tap()

        let pressActions = app.buttons["Actions for Editing Press"]
        XCTAssertTrue(pressActions.waitForExistence(timeout: 8))
        pressActions.tap()
        app.buttons["Replace exercise"].tap()
        let replacement = app.navigationBars["Replace exercise"]
        XCTAssertTrue(replacement.waitForExistence(timeout: 8))
        let search = app.textFields["Find exercise"]
        XCTAssertFalse(app.buttons["ZZZ Editing Row"].exists)
        search.tap()
        search.typeText("ZZZ Editing Row")
        let row = app.buttons["ZZZ Editing Row"]
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
        let recent = app.buttons["Editing Smith Machine"]
        let older = app.buttons["A Spare Pulley"]
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        XCTAssertTrue(older.exists)
        XCTAssertLessThan(recent.frame.minY, older.frame.minY)
        app.buttons["exercise-picker-equipment"].tap()
        let equipmentSearch = app.searchFields["Find equipment"]
        XCTAssertTrue(equipmentSearch.waitForExistence(timeout: 8))
        equipmentSearch.tap()
        equipmentSearch.typeText("Spare")
        XCTAssertTrue(older.waitForExistence(timeout: 8))
        older.tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 8))
        recent.tap()
        let save = replacement.buttons["Save replacement"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"),
                                              object: save)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        save.tap()
        XCTAssertTrue(replacement.waitForNonExistence(timeout: 8))

        let rowActions = app.buttons["Actions for ZZZ Editing Row"]
        XCTAssertTrue(rowActions.waitForExistence(timeout: 8))
        rowActions.tap()
        app.buttons["Move exercise"].tap()
        let mover = app.navigationBars["Move exercise"]
        XCTAssertTrue(mover.waitForExistence(timeout: 8))
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Editing Curl")).firstMatch.tap()
        let superset = app.staticTexts["Superset 1"]
        XCTAssertTrue(superset.waitForExistence(timeout: 8))

        rowActions.tap()
        app.buttons["Move exercise"].tap()
        XCTAssertTrue(mover.waitForExistence(timeout: 8))
        app.buttons["Move to its own block"].tap()
        XCTAssertTrue(superset.waitForNonExistence(timeout: 8))
        app.buttons["Done editing"].tap()
        checkSummarySet(app, value: "42.5 kg · 9 reps")
        openExercise(app, named: "ZZZ Editing Row")
        XCTAssertTrue(app.staticTexts["9 reps"].waitForExistence(timeout: 8))
        let loggedSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "logged-set-")).firstMatch
        XCTAssertTrue(loggedSet.waitForExistence(timeout: 8))
        loggedSet.tap()
        let editSet = app.navigationBars["Edit set"]
        XCTAssertTrue(editSet.waitForExistence(timeout: 8))
        let plateBreakdown = app.staticTexts["plate-loading-breakdown"]
        for _ in 0..<3 where !plateBreakdown.isHittable { app.swipeUp() }
        XCTAssertTrue(plateBreakdown.waitForExistence(timeout: 8))
        XCTAssertEqual(plateBreakdown.label, "1 × 10 kg + 1 × 1.25 kg")
        XCTAssertEqual(app.staticTexts["plate-loading-total"].label, "Total load: 42.5 kg")
        attachScreenshot(app, named: "Plate loading guide")
        editSet.buttons["Cancel"].tap()
        XCTAssertTrue(editSet.waitForNonExistence(timeout: 8))

        let editVariations = app.buttons["Edit variations"]
        for _ in 0..<3 where !editVariations.isHittable { app.swipeUp() }
        XCTAssertTrue(editVariations.isHittable)
        editVariations.tap()
        let editor = app.navigationBars["Exercise variations"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        app.buttons["variation-grip"].tap()
        app.buttons["Wide"].tap()
        app.buttons["variation-stance"].tap()
        app.buttons["Sumo"].tap()
        app.buttons["variation-bar"].tap()
        app.buttons["Trap Bar"].tap()
        let angle = app.textFields["variation-angle"]
        angle.tap()
        angle.typeText("-15")
        editor.buttons["Save"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        app.buttons["finish-exercise"].tap()
        let summary = app.buttons.matching(identifier: "workout-exercise").matching(NSPredicate(
            format: "label CONTAINS %@", "Wide Grip · Sumo · -15° · Trap Bar")).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 8))
        checkSummarySet(app, value: "42.5 kg · 9 reps")

        openExercise(app, named: "ZZZ Editing Row")
        let changeEquipment = app.buttons["change-workout-equipment"]
        for _ in 0..<3 where !changeEquipment.isHittable { app.swipeUp() }
        tapWhenReady(changeEquipment)
        let equipmentPicker = app.navigationBars["Change equipment"]
        XCTAssertTrue(equipmentPicker.waitForExistence(timeout: 8))
        XCTAssertFalse(app.textFields["Find exercise"].exists)
        tapWhenReady(older)
        tapWhenReady(equipmentPicker.buttons["Save equipment"])
        XCTAssertTrue(equipmentPicker.waitForNonExistence(timeout: 8))
        let equipment = app.descendants(matching: .any).matching(identifier: "workout-exercise-equipment").firstMatch
        for _ in 0..<3 where !equipment.exists { app.swipeUp() }
        XCTAssertTrue(equipment.waitForExistence(timeout: 8))
        XCTAssertEqual(equipment.value as? String, "A Spare Pulley")
        let addPhoto = app.buttons["add-workout-equipment-photo"]
        for _ in 0..<3 where !addPhoto.isHittable { app.swipeUp() }
        tapWhenReady(addPhoto)
        let upload = app.navigationBars["Add equipment photo"]
        XCTAssertTrue(app.buttons["Choose from Photos"].waitForExistence(timeout: 8))
        tapWhenReady(upload.buttons["Cancel"])
        tapWhenReady(app.buttons["finish-exercise"])

        let equipmentRows = app.buttons.matching(identifier: "workout-exercise")
        let original = equipmentRows.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                                             "Editing Smith Machine", "42.5 kg · 9 reps")).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 8))
        XCTAssertTrue(original.label.contains("Seat 4 · Pin 0"))
        let switched = equipmentRows.matching(NSPredicate(format: "label CONTAINS %@", "A Spare Pulley")).firstMatch
        for _ in 0..<3 where !switched.exists { app.swipeUp() }
        XCTAssertTrue(switched.exists)
        XCTAssertFalse(switched.label.contains("Seat 4 · Pin 0"))
    }

    @MainActor
    func testNativeWorkoutCanLogASetAndFinish() throws {
        let app = launch()
        submitPassword(app, email: "system@example.com")
        verify(app, code: "31415926")

        checkTrainingDashboard(app)
        checkPreviousWorkout(app)
        let active = app.buttons["Continue workout"]
        XCTAssertTrue(active.waitForExistence(timeout: 15))
        let workoutID = active.identifier.dropFirst("active-workout-".count)
        XCTAssertFalse(workoutID.isEmpty)
        active.tap()
        XCTAssertTrue(app.buttons["Add exercise"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["log-set"].exists)
        checkSummarySet(app, value: "42.5 kg · 9 reps")
        let editExercises = app.buttons["Edit exercises"]
        XCTAssertTrue(editExercises.isHittable)
        editExercises.tap()
        let doneEditing = app.buttons["Done editing"]
        XCTAssertTrue(doneEditing.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["finish-workout"].exists)
        doneEditing.tap()
        XCTAssertTrue(app.buttons["finish-workout"].waitForExistence(timeout: 8))
        checkAddAndRemoveExercise(app)
        attachScreenshot(app, named: "Workout summary")
        let hideActivity = app.buttons["Hide Live Activity"]
        let showActivity = app.buttons["Show Live Activity"]
        if showActivity.exists { showActivity.tap() }
        XCTAssertTrue(hideActivity.waitForExistence(timeout: 8))
        hideActivity.tap()
        XCTAssertTrue(showActivity.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["finish-workout"].exists)
        openExercise(app)
        let startTimer = app.buttons["Start rest timer"]
        XCTAssertTrue(startTimer.waitForExistence(timeout: 8))
        XCTAssertEqual(startTimer.value as? String, "90 seconds")
        startTimer.tap()
        let clock = app.staticTexts["rest-countdown"]
        XCTAssertTrue(clock.waitForExistence(timeout: 8))
        checkRestTimerExpansion(app, countdown: clock)
        let subtract = app.buttons["Subtract 15 seconds"]
        // Reduce the 90-second default to 30. Let the timer expire naturally
        // so XCTest never tries to tap a control during the completion transition.
        for _ in 0..<4 { subtract.tap() }
        XCTAssertTrue(app.staticTexts["Rest complete"].waitForExistence(timeout: 40))
        attachScreenshot(app, named: "Rest timer complete")
        app.buttons["Dismiss"].tap()
        XCTAssertTrue(startTimer.waitForExistence(timeout: 8))
        XCTAssertEqual(startTimer.value as? String, "30 seconds")

        let defaultDuration = app.buttons["Default rest duration"]
        XCTAssertTrue(defaultDuration.waitForExistence(timeout: 8))
        defaultDuration.tap()
        let durationEditor = app.navigationBars["Default rest duration"]
        XCTAssertTrue(durationEditor.waitForExistence(timeout: 8))
        let configuredDuration = app.steppers.matching(identifier: "rest-default-stepper")
            .matching(NSPredicate(format: "label == %@", "Rest duration: 0:30")).firstMatch
        XCTAssertTrue(configuredDuration.waitForExistence(timeout: 8))
        let increment = app.buttons["rest-default-stepper-Increment"]
        XCTAssertTrue(increment.waitForExistence(timeout: 8))
        for _ in 0..<6 { increment.tap() }
        durationEditor.buttons["Save"].tap()
        XCTAssertTrue(durationEditor.waitForNonExistence(timeout: 8))
        XCTAssertEqual(startTimer.value as? String, "120 seconds")

        app.buttons["finish-exercise"].tap()
        app.launchArguments = []
        app.terminate()
        app.launch()
        openActiveWorkout(app)
        XCTAssertTrue(showActivity.waitForExistence(timeout: 8))
        showActivity.tap()
        XCTAssertTrue(hideActivity.waitForExistence(timeout: 8))
        openExercise(app)
        XCTAssertTrue(startTimer.waitForExistence(timeout: 8))
        XCTAssertEqual(startTimer.value as? String, "120 seconds")

        logSet(app, weight: "51", reps: "9", rpe: "8")
        XCTAssertTrue(app.staticTexts["RPE 8"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["9 reps"].waitForExistence(timeout: 10))
        let automaticRest = try XCTUnwrap(Int(clock.label.split(separator: " ").first ?? ""))
        XCTAssertGreaterThan(automaticRest, 90)
        // Edit the set while its effort label identifies it uniquely. A swipe
        // action can leave the list dismissing its controls after deletion.
        let savedSet = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "logged-set-"))
            .containing(.staticText, identifier: "RPE 8").firstMatch
        tapWhenReady(savedSet)
        let setEditor = app.navigationBars["Edit set"]
        XCTAssertTrue(setEditor.waitForExistence(timeout: 8))
        replaceText(in: app.textFields["set-rir"], with: "2")
        XCTAssertTrue((app.textFields["set-rpe"].value as? String ?? "").isEmpty)
        app.buttons["save-set"].tap()
        XCTAssertTrue(setEditor.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["RIR 2"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["RPE 8"].exists)
        attachScreenshot(app, named: "Focused exercise")
        checkSetSwipes(app)
        XCTAssertTrue(app.staticTexts["RIR 2"].waitForExistence(timeout: 8))
        let extensionButton = app.buttons["Add 15 seconds"]
        XCTAssertTrue(extensionButton.waitForExistence(timeout: 8))
        let beforeExtension = try XCTUnwrap(Int(clock.label.split(separator: " ").first ?? ""))
        extensionButton.tap()
        let expectedLabels = (7...15).map { "\(beforeExtension + $0) seconds remaining" }
        let extended = app.staticTexts.matching(identifier: "rest-countdown")
            .matching(NSPredicate(format: "label IN %@", expectedLabels)).firstMatch
        XCTAssertTrue(extended.waitForExistence(timeout: 5))
        attachScreenshot(app, named: "Rest timer active")
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        _ = springboard.icons.firstMatch.waitForExistence(timeout: 5)
        let activity = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        activity.name = "Workout Live Activity"
        activity.lifetime = .keepAlways
        add(activity)
        app.launchArguments = []
        app.open(try XCTUnwrap(URL(string: "haearn-fixture://current-workout")))
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 8))
        openExercise(app)
        XCTAssertTrue(clock.waitForExistence(timeout: 8))
        app.buttons["Skip"].tap()
        XCTAssertTrue(startTimer.waitForExistence(timeout: 8))

        let fixturePort = app.launchEnvironment["HAEARN_FIXTURE_PORT"]
        app.launchArguments = []
        app.terminate()
        app.launchEnvironment["HAEARN_FIXTURE_PORT"] = "65534"
        app.launch()
        openActiveWorkout(app)
        XCTAssertTrue(app.staticTexts["Offline"].waitForExistence(timeout: 10))
        openExercise(app)
        logSet(app, weight: "61", reps: "7")
        XCTAssertTrue(app.staticTexts["Pending set"].waitForExistence(timeout: 10))

        app.terminate()
        app.launch()
        openActiveWorkout(app)
        openExercise(app)
        XCTAssertTrue(app.staticTexts["Pending set"].waitForExistence(timeout: 10))
        app.buttons["finish-exercise"].tap()
        XCTAssertTrue(app.buttons["Add exercise"].waitForExistence(timeout: 8))
        checkSummarySet(app, value: "51 kg · 9 reps")
        requestFinish(app)
        XCTAssertTrue(app.staticTexts["Finish pending"].waitForExistence(timeout: 10))

        app.terminate()
        app.launchEnvironment["HAEARN_FIXTURE_PORT"] = fixturePort
        app.launch()
        let recent = app.buttons["recent-workout-\(workoutID)"]
        XCTAssertTrue(recent.waitForExistence(timeout: 15))
        recent.tap()
        openExercise(app)
        XCTAssertTrue(app.staticTexts["7 reps"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts.matching(identifier: "7 reps").count, 1)
        XCTAssertFalse(app.staticTexts["Pending set"].exists)
        app.buttons["finish-exercise"].tap()
        XCTAssertTrue(app.navigationBars["Workout"].waitForExistence(timeout: 8))
        // The list restores the exercise row's scroll position. Reveal the overview first.
        for _ in 0..<3 where !app.staticTexts["workout-status"].isHittable { app.swipeDown() }
        let completed = app.staticTexts.matching(identifier: "workout-status")
            .matching(NSPredicate(format: "label CONTAINS %@", "Completed")).firstMatch
        XCTAssertTrue(completed.waitForExistence(timeout: 10))

        attachScreenshot(app, named: "Native workout complete")
        let share = app.buttons["Share workout"]
        XCTAssertTrue(share.waitForExistence(timeout: 8))
        share.tap()
        XCTAssertTrue(app.navigationBars["Share workout"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testNativeOfflineSetSurvivesRemovedExerciseAndUnblocksWorkout() async throws {
        let scenario = try XCTUnwrap(ProcessInfo.processInfo.environment["HAEARN_OFFLINE_WORKOUT"])
        let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(scenario.utf8)) as? [String: Any])
        let token = try XCTUnwrap(fixture["access_token"] as? String)
        let workoutId = try XCTUnwrap(fixture["workout_id"] as? Int)
        let exerciseId = try XCTUnwrap(fixture["exercise_id"] as? Int)

        let app = launch()
        submitPassword(app, email: "offline@example.com")
        verify(app, code: "31415926")
        openActiveWorkout(app)
        openExercise(app, named: "Bench Press")

        let fixturePort = app.launchEnvironment["HAEARN_FIXTURE_PORT"]
        app.terminate()
        app.launchArguments = []
        app.launchEnvironment["HAEARN_FIXTURE_PORT"] = "65534"
        app.launch()
        openActiveWorkout(app)
        XCTAssertTrue(app.staticTexts["Offline"].waitForExistence(timeout: 10))
        openExercise(app, named: "Bench Press")
        logSet(app, weight: "61", reps: "7")
        XCTAssertTrue(app.staticTexts["Pending set"].waitForExistence(timeout: 10))
        app.buttons["finish-exercise"].tap()
        openExercise(app, named: "Custom Squat")
        logSet(app, weight: "74", reps: "5")
        XCTAssertTrue(app.staticTexts["Pending set"].waitForExistence(timeout: 10))
        app.terminate()

        try await removeFixtureExercise(workoutId: workoutId, exerciseId: exerciseId, token: token)
        app.launchEnvironment["HAEARN_FIXTURE_PORT"] = fixturePort
        app.launch()
        let review = app.buttons["Review pending changes"]
        XCTAssertTrue(review.waitForExistence(timeout: 15))
        review.tap()
        XCTAssertTrue(app.staticTexts["This workout or exercise is unavailable."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["61 lbs · 7 reps"].exists)
        XCTAssertTrue(app.staticTexts["74 lbs · 5 reps"].exists)
        attachScreenshot(app, named: "Offline workout conflict recovery")

        app.buttons["Sync now"].tap()
        XCTAssertTrue(app.staticTexts["This workout or exercise is unavailable."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["74 lbs · 5 reps"].exists)
        app.buttons["Discard set"].firstMatch.tap()
        app.alerts["Discard pending change?"].buttons["Discard"].tap()
        XCTAssertTrue(app.staticTexts["61 lbs · 7 reps"].waitForNonExistence(timeout: 8))
        app.buttons["Sync now"].tap()
        XCTAssertTrue(app.staticTexts["No pending workout changes"].waitForExistence(timeout: 10))

        app.navigationBars["Pending workout changes"].buttons["Workouts"].tap()
        openActiveWorkout(app)
        openExercise(app, named: "Custom Squat")
        XCTAssertEqual(app.staticTexts.matching(identifier: "5 reps").count, 1)
        XCTAssertFalse(app.staticTexts["Pending set"].exists)
    }

    @MainActor
    private func removeFixtureExercise(workoutId: Int, exerciseId: Int, token: String) async throws {
        let port = try XCTUnwrap(UInt16(ProcessInfo.processInfo.environment["HAEARN_FIXTURE_PORT"] ?? ""))
        let path = "workouts/\(workoutId)/exercises/\(exerciseId)"
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/api/v1/\(path)"))
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    @MainActor
    func testNativeWorkoutHistoryShowsFilteredTotalsAndSessionDetails() {
        let app = launch()
        submitPassword(app, email: "history@example.com")
        verify(app, code: "31415926")

        tapWhenReady(app.buttons["Workout history and calendar"])
        let workouts = app.descendants(matching: .any).matching(identifier: "history-total-workouts").firstMatch
        let sets = app.descendants(matching: .any).matching(identifier: "history-total-sets").firstMatch
        let volume = app.descendants(matching: .any).matching(identifier: "history-total-volume").firstMatch
        XCTAssertTrue(workouts.waitForExistence(timeout: 8))
        XCTAssertEqual(workouts.value as? String, "2")
        XCTAssertEqual(sets.value as? String, "3")
        XCTAssertEqual(volume.value as? String, "960 kg·reps")

        let north = app.buttons.matching(identifier: "workout-history-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "North Training")).firstMatch
        XCTAssertTrue(north.waitForExistence(timeout: 8))
        for detail in ["1 exercise", "3 sets", "45 min", "760 kg·reps", "Chest"] {
            XCTAssertTrue(north.label.contains(detail), north.label)
        }

        tapWhenReady(app.buttons["Filter workouts"])
        tapWhenReady(app.buttons["workout-history-gym"])
        tapWhenReady(app.buttons["North Training"])
        tapWhenReady(app.navigationBars["Filter workouts"].buttons["Apply"])
        let updated = NSPredicate(format: "value == %@", "1")
        let expectation = XCTNSPredicateExpectation(predicate: updated, object: workouts)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
        XCTAssertEqual(sets.value as? String, "2")
        XCTAssertEqual(volume.value as? String, "760 kg·reps")
        XCTAssertFalse(app.buttons.matching(identifier: "workout-history-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "South Training")).firstMatch.exists)
        attachScreenshot(app, named: "Filtered workout history")
    }

    @MainActor
    func testNativeWorkoutShowsPrescriptionAndFormCues() {
        let app = launch()
        submitPassword(app, email: "prescription@example.com")
        verify(app, code: "31415926")

        tapWhenReady(app.buttons["Continue workout"])
        let exercise = app.buttons["workout-exercise"]
        XCTAssertTrue(exercise.waitForExistence(timeout: 8))
        XCTAssertTrue(exercise.label.contains("1 of 3 working"))
        tapWhenReady(exercise)

        let load = app.staticTexts["prescription-target"]
        XCTAssertTrue(load.waitForExistence(timeout: 8))
        XCTAssertEqual(load.label, "3 sets · 8 reps · 200 lbs")
        let progress = app.descendants(matching: .any).matching(identifier: "prescription-working-sets").firstMatch
        XCTAssertEqual(progress.value as? String, "1 of 3")

        tapWhenReady(app.buttons["Form cues"])
        XCTAssertTrue(app.staticTexts["Keep your chest still"].exists)
        XCTAssertTrue(app.staticTexts["Pause at the finish"].exists)

        tapWhenReady(app.buttons["log-set"])
        let setTarget = app.descendants(matching: .any).matching(identifier: "set-prescription-target").firstMatch
        XCTAssertTrue(setTarget.waitForExistence(timeout: 8))
        XCTAssertEqual(setTarget.value as? String, "3 sets · 8 reps · 200 lbs")
        XCTAssertEqual(app.textFields["set-weight"].value as? String, "200")
        tapWhenReady(app.buttons["save-set"])

        let updated = NSPredicate(format: "value == %@", "2 of 3")
        let expectation = XCTNSPredicateExpectation(predicate: updated, object: progress)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
        tapWhenReady(app.buttons["finish-exercise"])
        XCTAssertTrue(exercise.label.contains("2 of 3 working"))
    }

    @MainActor
    func testNativeTemplateTargetUsesTheAccountWeightUnit() {
        let app = launch()
        submitPassword(app, email: "two@example.com")
        verify(app, code: "31415926")

        tapWhenReady(app.tabBars.buttons["Planning"])
        tapWhenReady(app.buttons["Workout templates"])
        tapWhenReady(app.navigationBars["Workout templates"].buttons["New template"])
        let name = app.textFields["template-name"]
        tapWhenReady(name)
        name.typeText("Pound targets")
        tapWhenReady(app.navigationBars["New template"].buttons["Save"])
        tapWhenReady(app.staticTexts["Pound targets"])
        tapWhenReady(app.buttons["Add exercise"])
        tapWhenReady(app.buttons["template-exercise-picker"])
        let search = app.textFields["Find exercise"]
        tapWhenReady(search)
        search.typeText("Bench Press")
        tapWhenReady(app.buttons["Bench Press"])

        let weight = app.textFields["template-target-weight"]
        tapWhenReady(weight)
        XCTAssertEqual(weight.label, "Target weight (lbs)")
        weight.typeText("100")
        tapWhenReady(app.navigationBars["Add template exercise"].buttons["Save"])
        XCTAssertTrue(app.staticTexts["100 lbs"].waitForExistence(timeout: 8))

        tapWhenReady(app.staticTexts["Bench Press"])
        XCTAssertTrue(weight.waitForExistence(timeout: 8))
        XCTAssertEqual(weight.value as? String, "100")
    }

    @MainActor
    func testNativePlanningCreatesATemplateAndProgram() {
        let app = launch()
        submitPassword(app, email: "one@example.com")
        verify(app, code: "31415926")

        let planning = app.tabBars.buttons["Planning"]
        XCTAssertTrue(planning.waitForExistence(timeout: 10))
        planning.tap()
        checkArchivedCycleHistory(app)
        app.buttons["Workout templates"].tap()
        app.navigationBars["Workout templates"].buttons["New template"].tap()
        let templateName = app.textFields["template-name"]
        XCTAssertTrue(templateName.waitForExistence(timeout: 8))
        templateName.tap()
        templateName.typeText("Native strength")
        app.navigationBars["New template"].buttons["Save"].tap()
        let createdTemplate = app.staticTexts["Native strength"]
        XCTAssertTrue(createdTemplate.waitForExistence(timeout: 8))
        createdTemplate.tap()
        let addExercise = app.buttons["Add exercise"]
        XCTAssertTrue(addExercise.waitForExistence(timeout: 8))
        addExercise.tap()
        app.buttons["template-exercise-picker"].tap()
        let exerciseSearch = app.textFields["Find exercise"]
        XCTAssertTrue(exerciseSearch.waitForExistence(timeout: 8))
        exerciseSearch.tap()
        exerciseSearch.typeText("Bench Press")
        let bench = app.buttons["Bench Press"]
        XCTAssertTrue(bench.waitForExistence(timeout: 8))
        bench.tap()
        let saveExercise = app.navigationBars["Add template exercise"].buttons["Save"]
        XCTAssertTrue(saveExercise.waitForExistence(timeout: 8))
        XCTAssertTrue(saveExercise.isEnabled)
        saveExercise.tap()
        XCTAssertTrue(app.staticTexts["Bench Press"].waitForExistence(timeout: 8))
        app.navigationBars["Native strength"].buttons["Workout templates"].tap()
        app.navigationBars["Workout templates"].buttons["Planning"].tap()

        app.buttons["Training programs"].tap()
        app.navigationBars["Training programs"].buttons["New program"].tap()
        let programName = app.textFields["program-name"]
        XCTAssertTrue(programName.waitForExistence(timeout: 8))
        programName.tap()
        programName.typeText("Native cycle")
        app.navigationBars["New program"].buttons["Save"].tap()
        let program = app.staticTexts["Native cycle"]
        XCTAssertTrue(program.waitForExistence(timeout: 8))
        program.tap()
        let addSession = app.buttons["Add scheduled session"]
        XCTAssertTrue(addSession.waitForExistence(timeout: 8))
        addSession.tap()
        let templatePicker = app.descendants(matching: .any).matching(identifier: "program-session-template").firstMatch
        XCTAssertTrue(templatePicker.waitForExistence(timeout: 8))
        templatePicker.tap()
        let template = app.buttons["Native strength"]
        XCTAssertTrue(template.waitForExistence(timeout: 8))
        template.tap()
        app.navigationBars["Add session"].buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Native strength"].waitForExistence(timeout: 8))

        app.buttons["Activate program"].tap()
        app.navigationBars["Activate program"].buttons["Activate"].tap()
        XCTAssertTrue(app.staticTexts["Active"].waitForExistence(timeout: 8))
        app.navigationBars["Native cycle"].buttons["Training programs"].tap()
        app.navigationBars["Training programs"].buttons["Planning"].tap()
        app.buttons["Today’s session"].tap()
        let active = app.descendants(matching: .any).matching(identifier: "today-active-program").firstMatch
        XCTAssertTrue(active.waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Native training plan")
    }

    @MainActor
    private func checkArchivedCycleHistory(_ app: XCUIApplication) {
        app.buttons["Program history"].tap()
        let archived = app.staticTexts["Archived strength cycle"]
        XCTAssertTrue(archived.waitForExistence(timeout: 10))
        archived.tap()
        let detail = app.navigationBars["Archived strength cycle"]
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        let adherence = app.descendants(matching: .any).matching(identifier: "cycle-history-adherence").firstMatch
        XCTAssertTrue(adherence.waitForExistence(timeout: 10))
        XCTAssertEqual(adherence.value as? String, "50%")
        let complete = app.staticTexts["Saved strength session"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10))
        if !complete.isHittable { app.swipeUp() }
        complete.tap()
        let session = app.navigationBars["Saved strength session"]
        XCTAssertTrue(session.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Open workout"].waitForExistence(timeout: 8))
        let workingSets = app.descendants(matching: .any).matching(identifier: "cycle-history-working-sets").firstMatch
        XCTAssertTrue(workingSets.waitForExistence(timeout: 8))
        XCTAssertEqual(workingSets.value as? String, "1 / 2")
        attachScreenshot(app, named: "Cycle adherence history")
        session.buttons["Archived strength cycle"].tap()
        let skipped = app.staticTexts["Saved skipped session"]
        if !skipped.isHittable { app.swipeUp() }
        XCTAssertTrue(skipped.waitForExistence(timeout: 8))
        skipped.tap()
        XCTAssertTrue(app.staticTexts["Evening shift"].waitForExistence(timeout: 8))
        app.navigationBars["Saved skipped session"].buttons["Archived strength cycle"].tap()
        detail.buttons["Program history"].tap()
        app.navigationBars["Program history"].buttons["Planning"].tap()
    }

    @MainActor
    private func checkAccountSecurityAndLibrary(_ app: XCUIApplication) {
        app.buttons["Account security"].tap()
        let installation = app.staticTexts["This installation"]
        XCTAssertTrue(installation.waitForExistence(timeout: 8))
        app.navigationBars["Account security"].buttons["Account"].tap()

        app.buttons["Training library"].tap()
        app.buttons["Gyms and equipment"].tap()
        let gym = app.staticTexts["MyString"]
        XCTAssertTrue(gym.waitForExistence(timeout: 8))
        gym.tap()
        XCTAssertTrue(app.navigationBars["MyString"].waitForExistence(timeout: 8))
        checkEquipmentPhotos(app)
        app.navigationBars["MyString"].buttons["Gyms"].tap()
        app.navigationBars["Gyms"].buttons["Training library"].tap()
        app.buttons["Exercise library"].tap()
        let filters = app.buttons["exercise-library-filters"]
        XCTAssertTrue(filters.waitForExistence(timeout: 8))
        filters.tap()
        let filterSheet = app.navigationBars["Exercise filters"]
        XCTAssertTrue(filterSheet.waitForExistence(timeout: 8))
        app.descendants(matching: .any).matching(identifier: "exercise-source-filter").firstMatch.tap()
        app.buttons["My exercises"].tap()
        app.descendants(matching: .any).matching(identifier: "exercise-load-filter").firstMatch.tap()
        app.buttons["Weighted"].tap()
        app.descendants(matching: .any).matching(identifier: "exercise-measurement-filter").firstMatch.tap()
        app.buttons["Reps"].tap()
        filterSheet.buttons["Done"].tap()
        XCTAssertTrue(filterSheet.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons.matching(identifier: "exercise-library-filters")
            .matching(NSPredicate(format: "label == %@", "Filters (3)")).firstMatch.waitForExistence(timeout: 8))

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("No such exercise")
        XCTAssertTrue(app.staticTexts["No matching exercises"].waitForExistence(timeout: 8))
        replaceText(in: search, with: "Custom Sq")
        let squat = app.staticTexts["Custom Squat"]
        XCTAssertTrue(squat.waitForExistence(timeout: 10))
        squat.tap()
        XCTAssertTrue(app.navigationBars["Custom Squat"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Working sets"].waitForExistence(timeout: 10))
        let session = app.descendants(matching: .any).matching(identifier: "exercise-history-session").firstMatch
        XCTAssertTrue(session.waitForExistence(timeout: 10))
        session.tap()
        XCTAssertTrue(app.buttons["Open workout"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "1 reps")).firstMatch.exists)
        attachScreenshot(app, named: "Native exercise history")
        app.navigationBars["Custom Squat"].buttons["Exercises"].tap()
        let exerciseNavigation = app.navigationBars["Exercises"]
        let backToLibrary = exerciseNavigation.buttons["Training library"]
        if !backToLibrary.exists {
            let closeSearch = exerciseNavigation.buttons.matching(NSPredicate(format: "label IN %@", ["Close", "Cancel"])).firstMatch
            XCTAssertTrue(closeSearch.waitForExistence(timeout: 8))
            closeSearch.tap()
        }
        XCTAssertTrue(backToLibrary.waitForExistence(timeout: 8))
        backToLibrary.tap()
        app.navigationBars["Training library"].buttons["Account"].tap()
    }

    @MainActor
    private func checkEquipmentPhotos(_ app: XCUIApplication) {
        let machine = app.staticTexts["Cable stack"]
        XCTAssertTrue(machine.waitForExistence(timeout: 10))
        machine.tap()
        let gallery = app.navigationBars["Equipment photos"]
        let link = app.buttons["Equipment photos"]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        if !link.isHittable { app.swipeUp() }
        link.tap()
        XCTAssertTrue(gallery.waitForExistence(timeout: 8))
        let image = app.images["equipment-photo-image"]
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Photo 1 of 2"].exists)
        app.buttons["Next photo"].tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 2"].waitForExistence(timeout: 8))
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        attachScreenshot(app, named: "Native equipment gallery")

        gallery.buttons["Add photo"].tap()
        let upload = app.navigationBars["Add equipment photo"]
        XCTAssertTrue(app.buttons["Choose from Photos"].waitForExistence(timeout: 8))
        XCTAssertFalse(upload.buttons["Save"].isEnabled)
        upload.buttons["Cancel"].tap()
        gallery.buttons["Delete photo"].tap()
        app.alerts["Delete this equipment photo?"].buttons["Delete"].tap()
        XCTAssertTrue(app.staticTexts["Photo 2 of 2"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(image.waitForExistence(timeout: 10))
        gallery.buttons["Equipment details"].tap()
        app.navigationBars["Equipment details"].buttons["Cancel"].tap()
    }

    @MainActor
    private func checkPreviousWorkout(_ app: XCUIApplication) {
        app.buttons["Workout history and calendar"].tap()
        XCTAssertTrue(app.navigationBars["Workout history"].waitForExistence(timeout: 15))
        app.buttons["Filter workouts"].tap()
        let editor = app.navigationBars["Filter workouts"]
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        tapWhenReady(app.buttons["workout-history-gym"])
        app.buttons["System Gym"].tap()
        tapWhenReady(app.buttons["workout-history-dates"])
        app.buttons["Date range"].tap()
        editor.buttons["Apply"].tap()
        XCTAssertTrue(app.staticTexts["No matching workouts"].waitForExistence(timeout: 15))

        app.buttons["Filter workouts"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        tapWhenReady(app.buttons["workout-history-dates"])
        app.buttons["Any date"].tap()
        editor.buttons["Apply"].tap()
        let previous = app.buttons.matching(identifier: "workout-history-row")
            .matching(NSPredicate(format: "label CONTAINS %@", "System Gym")).firstMatch
        XCTAssertTrue(previous.waitForExistence(timeout: 20))
        previous.tap()
        let coaching = app.buttons["Workout coaching"]
        XCTAssertTrue(coaching.waitForExistence(timeout: 8))
        coaching.tap()
        XCTAssertTrue(app.buttons["Analyse workout"].waitForExistence(timeout: 8))
        app.navigationBars["Workout coaching"].buttons["Workout"].tap()
        let saveTemplate = app.buttons["Save as template"]
        XCTAssertTrue(saveTemplate.waitForExistence(timeout: 8))
        saveTemplate.tap()
        XCTAssertTrue(app.navigationBars["Save as template"].waitForExistence(timeout: 8))
        app.navigationBars["Save as template"].buttons["Cancel"].tap()
        app.navigationBars["Workout"].buttons["Workout history"].tap()
        app.navigationBars["Workout history"].buttons["Workouts"].tap()
    }

    @MainActor
    private func checkTrainingDashboard(_ app: XCUIApplication) {
        let dashboard = app.buttons["Training dashboard"]
        XCTAssertTrue(dashboard.waitForExistence(timeout: 10))
        dashboard.tap()
        let workouts = app.staticTexts["Completed workouts over 8 weeks"]
        XCTAssertTrue(workouts.waitForExistence(timeout: 10))
        app.buttons["Load volume"].tap()
        XCTAssertTrue(app.staticTexts["Load volume over 12 weeks"].waitForExistence(timeout: 8))
        attachScreenshot(app, named: "Training dashboard")
        let history = app.buttons["training-history-analytics"]
        for _ in 0..<3 where !history.isHittable { app.swipeUp() }
        XCTAssertTrue(history.isHittable)
        history.tap()
        XCTAssertTrue(app.navigationBars["Training history"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Training cadence"].exists)
        let duration = app.staticTexts["Session duration"]
        for _ in 0..<3 where !duration.exists { app.swipeUp() }
        XCTAssertTrue(duration.exists)
        app.navigationBars["Training history"].buttons["Training dashboard"].tap()
        checkPersonalRecordTimeline(app)
        app.navigationBars["Training dashboard"].buttons["Workouts"].tap()
    }

    @MainActor
    private func checkPersonalRecordTimeline(_ app: XCUIApplication) {
        let link = app.buttons["personal-record-timeline"]
        for _ in 0..<4 where !link.isHittable { app.swipeUp() }
        XCTAssertTrue(link.isHittable)
        link.tap()
        let page = app.navigationBars["Personal records"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))

        let kind = app.buttons["personal-record-type"]
        kind.tap()
        app.buttons["Heavier set"].tap()
        let events = app.descendants(matching: .any).matching(identifier: "personal-record-event")
        let weightRecord = events.matching(NSPredicate(format: "label CONTAINS %@", "25 kg × 5")).firstMatch
        XCTAssertTrue(weightRecord.waitForExistence(timeout: 8))

        let context = app.buttons["personal-record-context"]
        context.tap()
        app.buttons["Timeline Press — No equipment"].tap()
        XCTAssertTrue(app.staticTexts["No records match these filters."].waitForExistence(timeout: 8))
        kind.tap()
        app.buttons["Set load"].tap()
        let loadRecord = events.matching(NSPredicate(format: "label CONTAINS %@", "350 kg·reps")).firstMatch
        XCTAssertTrue(loadRecord.waitForExistence(timeout: 8))
        page.buttons["Training dashboard"].tap()
    }

    @MainActor
    private func checkBodyMetrics(_ app: XCUIApplication) {
        app.tabBars.buttons["Progress"].tap()
        let add = app.navigationBars["Progress"].buttons["Log body metrics"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        let weight = app.textFields["body-metric-weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 8))
        weight.tap()
        weight.typeText("83")
        app.navigationBars["Log body metrics"].buttons["Save"].tap()

        let latest = app.descendants(matching: .any).matching(identifier: "latest-bodyweight").firstMatch
        XCTAssertTrue(latest.waitForExistence(timeout: 8))
        let latestReading = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "83 lbs"), object: latest)
        XCTAssertEqual(XCTWaiter.wait(for: [latestReading], timeout: 8), .completed)

        let filter = app.descendants(matching: .any).matching(identifier: "body-metric-filter").firstMatch
        for _ in 0..<3 where !filter.isHittable { app.swipeUp() }
        filter.tap()
        app.buttons["Weight"].tap()
        let entry = app.buttons["body-metric-entry"].firstMatch
        for _ in 0..<3 where !entry.isHittable { app.swipeUp() }
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        entry.tap()
        XCTAssertTrue(weight.waitForExistence(timeout: 8))
        XCTAssertEqual(weight.value as? String, "83")
        weight.tap()
        weight.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "84")
        app.navigationBars["Edit body metrics"].buttons["Save"].tap()

        let updated = app.staticTexts["84 lbs"]
        XCTAssertTrue(app.navigationBars["Edit body metrics"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(updated.waitForExistence(timeout: 8))
        let tabBar = app.tabBars.firstMatch
        for _ in 0..<3 where !entry.isHittable || entry.frame.midY >= tabBar.frame.minY {
            app.swipeUp()
        }
        XCTAssertTrue(entry.isHittable)
        XCTAssertLessThan(entry.frame.midY, tabBar.frame.minY)
        let rowTrailing = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        let rowLeading = entry.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
        rowTrailing.press(forDuration: 0.08, thenDragTo: rowLeading)
        tapWhenReady(app.buttons["Delete"])
        app.alerts["Delete this entry?"].buttons["Delete"].tap()
        XCTAssertTrue(updated.waitForNonExistence(timeout: 8))
        for _ in 0..<3 where !filter.isHittable { app.swipeDown() }
        filter.tap()
        app.buttons["Measurements"].tap()
        XCTAssertTrue(app.staticTexts["MyText"].waitForExistence(timeout: 8))
        for _ in 0..<4 where !app.buttons["Progress photos"].isHittable { app.swipeDown() }
    }

    @MainActor
    private func checkProgressPhotos(_ app: XCUIApplication) {
        app.buttons["Progress photos"].tap()
        let compare = app.buttons["Compare photos"]
        XCTAssertTrue(compare.waitForExistence(timeout: 10))
        compare.tap()
        let comparison = app.images.matching(identifier: "comparison-photo")
        XCTAssertTrue(comparison.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(comparison.count, 2)
        app.navigationBars["Compare photos"].buttons["Progress photos"].tap()

        let add = app.navigationBars["Progress photos"].buttons["Add photo"]
        XCTAssertTrue(add.waitForExistence(timeout: 8))
        add.tap()
        XCTAssertTrue(app.buttons["Choose from Photos"].waitForExistence(timeout: 8))
        app.navigationBars["Add progress photo"].buttons["Cancel"].tap()

        let checkIn = app.staticTexts["First check-in"]
        XCTAssertTrue(checkIn.waitForExistence(timeout: 8))
        checkIn.tap()
        XCTAssertTrue(app.images["progress-photo-image"].waitForExistence(timeout: 10))
        app.navigationBars["Progress photo"].buttons["Delete photo"].tap()
        app.alerts["Delete this progress photo?"].buttons["Delete"].tap()
        XCTAssertTrue(checkIn.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Second check-in"].exists)
    }

    @MainActor
    private func requestFinish(_ app: XCUIApplication) {
        app.buttons["finish-workout"].tap()
        let confirmation = app.buttons["confirm-finish-workout"].firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        confirmation.tap()
    }

    @MainActor
    private func openActiveWorkout(_ app: XCUIApplication) {
        tapWhenReady(app.buttons["Continue workout"])
    }

    @MainActor
    private func tapWhenReady(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"),
            object: element
        )
        guard XCTWaiter.wait(for: [ready], timeout: 45) == .completed else {
            XCTFail("Control did not become ready: \(element)", file: file, line: line)
            return
        }
        element.tap()
    }

    @MainActor
    private func checkSummarySet(_ app: XCUIApplication, value: String) {
        let recap = app.descendants(matching: .any).matching(identifier: "summary-set")
            .matching(NSPredicate(format: "label CONTAINS %@", value)).firstMatch
        XCTAssertTrue(app.staticTexts[value].exists || recap.waitForExistence(timeout: 8))
    }

    @MainActor
    private func checkAddAndRemoveExercise(_ app: XCUIApplication) {
        app.buttons["Add exercise"].tap()
        let search = app.textFields["Find exercise"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.tap()
        search.typeText("Bench Press")
        let result = app.buttons["Bench Press"]
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        result.tap()
        let add = app.navigationBars["Choose exercise"].buttons["Add to workout"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true AND hittable == true"),
                                              object: add)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 8), .completed)
        add.tap()

        let added = app.buttons.matching(identifier: "workout-exercise").element(boundBy: 1)
        XCTAssertTrue(added.waitForExistence(timeout: 8))
        app.swipeUp()
        XCTAssertTrue(added.isHittable)
        added.swipeLeft()
        let confirmation = app.alerts["Remove exercise?"]
        if !confirmation.exists {
            let remove = app.buttons["Delete"]
            XCTAssertTrue(remove.waitForExistence(timeout: 8))
            remove.tap()
        }
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        confirmation.buttons["Remove exercise"].tap()
        XCTAssertTrue(added.waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["workout-exercise"].firstMatch.exists)
    }

    @MainActor
    private func checkRestTimerExpansion(_ app: XCUIApplication, countdown: XCUIElement) {
        let handle = app.buttons["rest-timer-size"]
        let addTime = app.buttons["Add 15 seconds"]
        XCTAssertTrue(handle.waitForExistence(timeout: 8))
        XCTAssertEqual(handle.label, "Expand rest timer")
        let compactReadoutHeight = countdown.frame.height
        let compactControlHeight = addTime.frame.height

        let collapsedHandle = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        collapsedHandle.press(forDuration: 0.08, thenDragTo: collapsedHandle.withOffset(CGVector(dx: 0, dy: -110)))
        let collapse = app.buttons.matching(identifier: "rest-timer-size")
            .matching(NSPredicate(format: "label == %@", "Collapse rest timer")).firstMatch
        XCTAssertTrue(collapse.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(countdown.frame.height, compactReadoutHeight)
        XCTAssertGreaterThan(addTime.frame.height, compactControlHeight)
        XCTAssertTrue(app.buttons["Subtract 15 seconds"].isHittable)
        XCTAssertTrue(app.buttons["Skip"].isHittable)
        attachScreenshot(app, named: "Expanded rest timer")

        let expandedHandle = collapse.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        expandedHandle.press(forDuration: 0.08, thenDragTo: expandedHandle.withOffset(CGVector(dx: 0, dy: 110)))
        let expand = app.buttons.matching(identifier: "rest-timer-size")
            .matching(NSPredicate(format: "label == %@", "Expand rest timer")).firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 8))
        XCTAssertTrue(countdown.exists)
        XCTAssertEqual(addTime.frame.height, compactControlHeight, accuracy: 1)
    }

    @MainActor
    private func checkSetSwipes(_ app: XCUIApplication) {
        let sets = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "logged-set-"))
        let originalCount = sets.count
        XCTAssertGreaterThanOrEqual(originalCount, 2)
        let source = sets.element(boundBy: originalCount - 1)
        let sourceID = source.identifier
        source.swipeRight()
        let duplicate = app.buttons["Duplicate"]
        if duplicate.exists { duplicate.tap() }

        let last = sets.element(boundBy: originalCount)
        XCTAssertTrue(last.waitForExistence(timeout: 8))
        let copyID = last.identifier
        XCTAssertNotEqual(copyID, sourceID)
        let copy = app.buttons[copyID]
        copy.swipeLeft()
        let delete = app.buttons["Delete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 8))
        delete.tap()
        let confirmation = app.alerts["Delete this set?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        confirmation.buttons["Delete set"].tap()
        XCTAssertTrue(confirmation.waitForNonExistence(timeout: 8))
        XCTAssertTrue(copy.waitForNonExistence(timeout: 12))
        XCTAssertTrue(app.buttons[sourceID].exists)
        XCTAssertEqual(sets.count, originalCount)
    }

    @MainActor
    private func openExercise(_ app: XCUIApplication, named name: String? = nil) {
        let rows = app.buttons.matching(identifier: "workout-exercise")
        let row = name.map { rows.matching(NSPredicate(format: "label BEGINSWITH %@", $0)).firstMatch } ?? rows.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let handle = app.buttons["rest-timer-size"]
        if !row.isHittable || (handle.exists && row.frame.midY >= handle.frame.minY) {
            app.swipeUp()
        }
        row.tap()
        XCTAssertTrue(app.buttons["finish-exercise"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func logSet(_ app: XCUIApplication, weight value: String, reps count: String, rpe: String? = nil) {
        let log = app.buttons["log-set"].firstMatch
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        log.tap()

        let weight = app.textFields["set-weight"]
        XCTAssertTrue(weight.waitForExistence(timeout: 8))
        replaceText(in: weight, with: value)
        replaceText(in: app.textFields["set-metric"], with: count)
        if let rpe {
            let exertion = app.textFields["set-rpe"]
            let reserve = app.textFields["set-rir"]
            XCTAssertTrue(exertion.waitForExistence(timeout: 8))
            XCTAssertEqual(exertion.label, "RPE (1–10)")
            XCTAssertEqual(reserve.label, "RIR · Reps in reserve (0–10)")
            replaceText(in: reserve, with: "0")
            XCTAssertTrue((exertion.value as? String ?? "").isEmpty)
            replaceText(in: exertion, with: rpe)
            XCTAssertEqual(exertion.label, "RPE (1–10)")
            XCTAssertTrue((reserve.value as? String ?? "").isEmpty)
            attachScreenshot(app, named: "Labeled set fields")
        }
        app.buttons["save-set"].tap()
    }

    @MainActor
    private func replaceText(in field: XCUIElement, with text: String) {
        field.tap()
        if let old = field.value as? String, old != field.placeholderValue, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-reset-fixture-session"]
        app.launchEnvironment["HAEARN_FIXTURE_PORT"] = ProcessInfo.processInfo.environment["HAEARN_FIXTURE_PORT"]
        app.launch()
        return app
    }

    @MainActor
    private func submitPassword(_ app: XCUIApplication, email address: String) {
        let email = app.textFields["email"]
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true AND hittable == true"),
            object: email
        )
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 20), .completed)
        email.tap()
        typeCompleteText(address, into: email)
        let password = app.secureTextFields["password"]
        tapWhenReady(password)
        password.typeText("pass")
        password.typeText("word")
        tapWhenReady(app.buttons["Send sign-in code"])
    }

    @MainActor
    private func verify(_ app: XCUIApplication, code value: String) {
        let code = app.textFields["verification-code"]
        tapWhenReady(code)
        typeCompleteText(value, into: code)
        tapWhenReady(app.buttons["Verify and sign in"])
    }

    @MainActor
    private func typeCompleteText(_ text: String, into field: XCUIElement) {
        for _ in 0..<3 {
            let raw = field.value as? String
            let current = raw == field.placeholderValue ? "" : raw ?? ""
            if current == text { return }
            if text.hasPrefix(current) {
                field.typeText(String(text.dropFirst(current.count)))
            } else {
                replaceText(in: field, with: text)
            }
        }
        XCTAssertEqual(field.value as? String, text)
    }
}
