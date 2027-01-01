import Combine
import SwiftUI
import UserNotifications

@MainActor
final class HaearnModel: ObservableObject {
    enum Screen { case opening, signIn, verification(String), signedIn(MobileProfile) }

    @Published var screen = Screen.opening
    @Published var workouts: WorkoutIndex?
    @Published var workout: WorkoutDetail?
    @Published var gyms: [GymRecord] = []
    @Published var notificationFeed: MobileNotificationFeed?
    @Published private(set) var nativePushSelection: MobileNotification?
    @Published private(set) var nativePushStatus: String?
    @Published private var nativePushPreference = NativePushPreference.load() {
        didSet { NativePushPreference.save(nativePushPreference) }
    }
    @Published private(set) var pendingSets: [PendingWorkoutSet] = []
    @Published private(set) var pendingFinishId: Int?
    @Published private(set) var pendingFinishIssue: WorkoutSyncIssue?
    @Published private(set) var usingOfflineData = false
    @Published var busy = false
    @Published var error: String?
    @Published private(set) var workoutLinkPending = false
    @Published private var editedRestDefault: Int?

    private let api = MobileAPI()
    private let offlineStore = OfflineWorkouts()
    private var offlineState: OfflineWorkoutState?
    let restTimer = RestTimer()
    let workoutActivity = WorkoutLiveActivity()
    private var activityWorkoutID: Int?
    private var restDefaultSave: Task<Void, Never>?
    private var pendingNativePushLink: NativePushLink?
    private var nativePushDeviceToken: Data?

    init() {
        restTimer.onChange = { [weak self] in self?.reconcileWorkoutActivity() }
    }

    var activeWorkoutID: Int? { (offlineState?.index ?? workouts)?.activeId }

    var hasWorkoutInProgress: Bool {
        guard signedInAccountId != nil, let id = activeWorkoutID else { return false }
        return pendingFinishId != id
    }

    func equipmentThumbnail(machineId: Int, photoId: Int) async -> UIImage? {
        guard let account = signedInAccountId, !usingOfflineData else { return nil }
        let image = try? await api.equipmentThumbnail(machineId: machineId, photoId: photoId)
        guard !Task.isCancelled, account == signedInAccountId, !usingOfflineData else { return nil }
        return image
    }

    var signedInAccountId: Int? {
        if case .signedIn(let profile) = screen { return profile.id }
        return nil
    }

    var nativePushEnabled: Bool {
        nativePushPreference?.accountId == signedInAccountId && nativePushPreference?.enabled == true
    }

    func handleWorkoutLink(_ url: URL) {
        guard url == WorkoutActivityAttributes.workoutURL else { return }
        workoutLinkPending = true
    }

    func consumeWorkoutLink() {
        workoutLinkPending = false
    }

    private func reconcileWorkoutActivity() {
        guard let state = eligibleOfflineState(), let active = state.activeWorkout,
              active.finishedAt == nil, state.pendingFinishId != active.id else {
            if case .opening = screen { return }
            let wasTracking = activityWorkoutID != nil
            activityWorkoutID = nil
            if wasTracking { restTimer.clear() }
            restTimer.forgetSavedCountdown()
            workoutActivity.reconcile(nil)
            return
        }
        let previous = activityWorkoutID
        activityWorkoutID = active.id
        if let previous, previous != active.id {
            restTimer.clear()
        } else if previous == nil {
            restTimer.restore(accountID: state.profile.id, workoutID: active.id,
                fallback: workoutActivity.existingRest(for: active.id))
        }
        restTimer.remember(accountID: state.profile.id, workoutID: active.id)
        workoutActivity.reconcile(.init(accountID: state.profile.id, workout: active, pendingSets: state.pending,
            rest: restTimer.countdown))
    }

    var defaultRestSeconds: Int {
        guard case let .signedIn(profile) = screen else { return RestTimer.fallbackDuration }
        return editedRestDefault ?? offlineState?.pendingRestDefault ?? profile.defaultRestSeconds ?? RestTimer.fallbackDuration
    }

    func adjustRestTimer(by seconds: Int) {
        restTimer.adjust(seconds: seconds)
        setRestDefault(defaultRestSeconds + seconds)
    }

    func setRestDefault(_ seconds: Int) {
        guard case .signedIn = screen else { return }
        let bounded = min(RestTimer.defaultRange.upperBound, max(RestTimer.defaultRange.lowerBound, seconds))
        guard bounded != defaultRestSeconds else { return }
        editedRestDefault = bounded
        guard restDefaultSave == nil else { return }
        restDefaultSave = Task {
            defer {
                editedRestDefault = nil
                restDefaultSave = nil
            }
            await run(waitForIdle: true) {
                while let seconds = editedRestDefault {
                    guard var state = eligibleOfflineState() else { throw OfflineSyncError.workoutUnavailable }
                    state.pendingRestDefault = seconds
                    try await writeOfflineState(state)
                    guard editedRestDefault == seconds else { continue }
                    editedRestDefault = nil
                    try await syncRestDefault()
                }
            }
        }
    }

    private func syncRestDefault() async throws {
        guard let seconds = offlineState?.pendingRestDefault, case .signedIn(var profile) = screen else { return }
        do {
            profile.defaultRestSeconds = try await api.updateRestDefault(seconds)
            try await persistVerified {
                $0.profile = profile
                $0.pendingRestDefault = nil
            }
            screen = .signedIn(profile)
        } catch let error as URLError where error.permitsOfflineUse {
            // Keep the account-bound change available offline and retry on the next foreground session.
        }
    }

    private func refreshRestDefault() async {
        await run(waitForIdle: true) {
            if offlineState?.pendingRestDefault != nil {
                try await syncRestDefault()
            } else if case .signedIn(let current) = screen {
                do {
                    let profile = try await api.profile()
                    guard profile.defaultRestSeconds != current.defaultRestSeconds else { return }
                    try await persistVerified { $0.profile = profile }
                    screen = .signedIn(profile)
                } catch let error as URLError where error.permitsOfflineUse {
                    // Continue to use the account default from the offline cache.
                }
            }
        }
    }

    func restore() async {
        guard case .opening = screen else { return }
        #if IOS_FIXTURE && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-reset-fixture-session") {
            try? await api.forget()
            try? await offlineStore.clear()
        }
        #endif
        await run {
            do {
                if let profile = try await api.restore() {
                    try await openSession(profile)
                } else {
                    try await offlineStore.clear()
                    clearSession()
                }
            } catch let error as URLError where error.permitsOfflineUse {
                guard let binding = try await api.offlineBinding(),
                      let saved = try await offlineStore.read(), saved.canRestore(binding: binding, at: .now) else { throw error }
                offlineState = saved
                pendingSets = saved.pending
                pendingFinishId = saved.pendingFinishId
                pendingFinishIssue = saved.pendingFinishIssue
                workouts = saved.index
                workout = saved.activeWorkout
                usingOfflineData = true
                await displaySession(saved.profile)
            }
        }
    }

    func endLocalSessionAfterAccountChange() async {
        await run {
            defer { clearSession() }
            try await api.forget()
            try await offlineStore.clear()
        }
    }

    func challenge(email: String, password: String) async {
        await run { screen = .verification(try await api.challenge(email: email, password: password)) }
    }

    func verify(_ id: String, code: String) async {
        await run { try await openSession(api.verify(challengeId: id, code: code)) }
    }

    @Published var watchApproval: WatchApproval?
    private var approvingWatch = false

    func listenForWatchSignIn() {
        WorkoutCompanion.onApproval = { [weak self] request in
            guard let self else { request.respond(); return }
            self.requestWatchSignIn(request)
        }
    }

    func requestWatchSignIn(_ request: WatchApproval) {
        guard case .signedIn = screen, request.valid, !approvingWatch, watchApproval == nil,
              UIApplication.shared.applicationState == .active else { request.respond(); return }
        watchApproval = request
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            if self?.watchApproval?.id == request.id { self?.watchApproval = nil }
            request.respond()
        }
    }

    func approveWatchSignIn(_ request: WatchApproval, owner: Int?) async {
        guard let owner, signedInAccountId == owner, !approvingWatch, request.valid else { request.respond(); return }
        approvingWatch = true
        defer { approvingWatch = false; request.respond() }
        await run(waitForIdle: true) {
            guard owner == signedInAccountId, request.valid, UIApplication.shared.applicationState == .active else { return }
            let code = try await api.approveWatch(challenge: request.challenge)
            guard owner == signedInAccountId, UIApplication.shared.applicationState == .active else { return }
            request.respond(code)
        }
    }

    func cancelWatchSignIn() {
        watchApproval?.respond()
        watchApproval = nil
    }

    func signOut() async {
        await run {
            do {
                try await api.signOut()
            } catch let error as URLError where error.permitsOfflineUse {
                try await api.forget()
            }
            clearSession()
            try await offlineStore.clear()
        }
    }

    func loadWorkouts() async {
        await run(waitForIdle: true) {
            do {
                let index = try await api.workouts()
                defer { workouts = offlineState?.index ?? index }
                try await persistVerified { state in
                    state.index = index
                    if state.activeWorkout?.id != index.activeId { state.activeWorkout = nil }
                }
                try await flushPendingWorkoutChanges()
                try await syncRestDefault()
            } catch let error as URLError where error.permitsOfflineUse {
                guard let snapshot = eligibleOfflineState() else { throw error }
                usingOfflineData = true
                workouts = snapshot.index
            }
        }
    }

    func loadNotifications(quietly: Bool = false) async {
        guard case .signedIn = screen else { return }
        await run {
            do {
                await displayNotifications(try await api.notifications())
            } catch is URLError where quietly {
                return
            }
        }
    }

    func markNotificationRead(_ id: Int) async -> Bool {
        await run { await displayNotifications(try await api.markNotificationRead(id)) }
    }

    func markAllNotificationsRead() async {
        await run { await displayNotifications(try await api.markAllNotificationsRead()) }
    }

    func setNativePushEnabled(_ enabled: Bool) async {
        guard NativePushEnvironment.current != nil, let account = signedInAccountId else { return }
        if enabled {
            await run(waitForIdle: true) {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) else {
                    nativePushStatus = "Notifications are disabled in iOS Settings."
                    return
                }
                nativePushPreference = .init(accountId: account, enabled: true, binding: nil)
                await restTimer.refreshAuthorization()
                nativePushStatus = "Registering this iPhone"
                UIApplication.shared.registerForRemoteNotifications()
            }
        } else {
            nativePushPreference = .init(accountId: account, enabled: false, binding: nil)
            nativePushSelection = nil
            pendingNativePushLink = nil
            dismissNativePushAlerts()
            UIApplication.shared.unregisterForRemoteNotifications()
            await syncNativePushAuthorization()
        }
    }

    func syncNativePushAuthorization() async {
        guard NativePushEnvironment.current != nil, let account = signedInAccountId,
              let preference = nativePushPreference, preference.accountId == account else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard preference == nativePushPreference, account == signedInAccountId else { return }
        if preference.enabled && [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) {
            UIApplication.shared.registerForRemoteNotifications()
            return
        }
        dismissNativePushAlerts()
        UIApplication.shared.unregisterForRemoteNotifications()
        await run(waitForIdle: true) {
            guard preference == nativePushPreference else { return }
            do {
                try await api.deleteNativePushRegistration()
                nativePushPreference = preference.enabled ? .init(accountId: account, enabled: true, binding: nil) : nil
                nativePushStatus = preference.enabled ? "Notifications are disabled in iOS Settings." : nil
            } catch is URLError {
                nativePushStatus = "Removal from Haearn will retry when online."
            }
        }
    }

    func registerNativePushToken(_ token: Data) async {
        guard let environment = NativePushEnvironment.current, nativePushEnabled else { return }
        nativePushDeviceToken = token
        await run(waitForIdle: true) {
            guard token == nativePushDeviceToken, nativePushEnabled, let account = signedInAccountId else { return }
            do {
                let hex = token.map { String(format: "%02x", $0) }.joined()
                let binding = try await api.registerForNativePush(token: hex, environment: environment)
                guard nativePushEnabled, signedInAccountId == account else { return }
                nativePushPreference = .init(accountId: account, enabled: true, binding: binding)
                nativePushStatus = nil
            } catch is URLError {
                nativePushStatus = "Registration will retry when online."
            }
        }
    }

    func nativePushRegistrationFailed() {
        guard nativePushEnabled else { return }
        nativePushStatus = "This iPhone could not register for push alerts."
    }

    func acceptsNativePush(_ link: NativePushLink) -> Bool {
        guard let account = signedInAccountId else { return false }
        return nativePushPreference?.accepts(link, accountId: account) == true
    }

    func receiveNativePush(_ link: NativePushLink) async {
        if case .opening = screen {
            pendingNativePushLink = link
            return
        }
        guard acceptsNativePush(link) else { return }
        if link.kind == .restTimer {
            handleWorkoutLink(WorkoutActivityAttributes.workoutURL)
        } else {
            await run(waitForIdle: true) {
                guard acceptsNativePush(link) else { return }
                nativePushSelection = try await api.notification(link.id)
            }
        }
    }

    func consumeNativePushSelection() -> MobileNotification? {
        defer { nativePushSelection = nil }
        return nativePushSelection
    }

    private func dismissNativePushAlerts() {
        Task {
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications()
            let remote = delivered.filter { NativePushLink(userInfo: $0.request.content.userInfo) != nil }
            center.removeDeliveredNotifications(withIdentifiers: remote.map { $0.request.identifier })
        }
    }

    func enableRestAlerts() async {
        await run {
            try await restTimer.enableAlerts()
            await displayNotifications(notificationFeed)
        }
    }

    private func displayNotifications(_ feed: MobileNotificationFeed?) async {
        notificationFeed = feed
        try? await UNUserNotificationCenter.current().setBadgeCount(feed?.unreadCount ?? 0)
    }

    private var workoutNeedingPhotoRefresh: Int?

    func equipmentPhotosChanged(machineId: Int) {
        guard let workout, workout.blocks.contains(where: { block in
            block.exercises.contains { $0.loggingContext?.machineId == machineId }
        }) else { return }
        workoutNeedingPhotoRefresh = workout.id
    }

    func loadWorkoutSummary(_ id: Int) async {
        if workout?.id != id || workoutNeedingPhotoRefresh == id { await loadWorkout(id) }
    }

    func loadWorkout(_ id: Int) async {
        await run(waitForIdle: true) {
            do {
                let detail = try await api.workout(id)
                workoutNeedingPhotoRefresh = nil
                workout = detail
                try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
                try await flushPendingWorkoutChanges()
                try await syncRestDefault()
            } catch let error as URLError where error.permitsOfflineUse {
                guard let cached = eligibleOfflineState()?.activeWorkout, cached.id == id else { throw error }
                usingOfflineData = true
                workout = cached
            }
        }
    }

    func loadGyms() async -> Bool {
        await run { gyms = try await api.libraryGyms() }
    }

    func loadShareText(_ id: Int) async -> String? {
        var text: String?
        await run { text = try await api.shareText(id) }
        return text
    }

    func saveNotes(workoutId: Int, exerciseId: Int, session: String, persistent: String) async -> Bool {
        await run {
            let detail = try await api.saveNotes(workoutId: workoutId, exerciseId: exerciseId, session: session, persistent: persistent)
            workout = detail
            try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
        }
    }

    func start(gymId: Int) async -> Int? {
        var result: Int?
        await run {
            let started = try await api.start(gymId: gymId)
            workout = started
            try await persistVerified { updateCachedWorkout(&$0, detail: started) }
            result = started.id
        }
        return result
    }

    func finish(_ id: Int) async {
        await run {
            guard var state = eligibleOfflineState(), state.activeWorkout?.id == id else {
                throw OfflineSyncError.workoutUnavailable
            }
            state.pendingFinishId = id
            state.pendingFinishIssue = nil
            try await writeOfflineState(state)
            do {
                try await flushPendingWorkoutChanges()
            } catch let error as URLError where error.permitsOfflineUse {
                usingOfflineData = true
            }
            restTimer.clear()
        }
    }

    func changeWorkout(_ operation: (MobileAPI) async throws -> WorkoutDetail) async -> Int? {
        var id: Int?
        await run {
            let detail = try await operation(api)
            workout = detail
            try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
            id = detail.id
        }
        return id
    }

    func removeWorkout(_ id: Int) async -> Bool {
        await run {
            try await api.deleteWorkout(id)
            workout = nil
            try await persistVerified { state in
                if state.activeWorkout?.id == id { state.activeWorkout = nil }
                if let index = state.index {
                    state.index = WorkoutIndex(activeId: index.activeId == id ? nil : index.activeId,
                        workouts: index.workouts.filter { $0.id != id })
                }
            }
            if activeWorkoutID == nil { restTimer.clear() }
        }
    }

    func addExercise(workoutId: Int, exerciseId: Int, machineId: Int?, blockId: Int?) async -> Bool {
        await run {
            let detail = try await api.addExercise(workoutId, exerciseId: exerciseId, machineId: machineId, blockId: blockId)
            workout = detail
            try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
        }
    }

    func saveSet(workoutId: Int, exerciseId: Int, setId: Int?, requestId: UUID, input: SetInput,
                 loggingContext: WorkoutLoggingContext? = nil, expectedRevision: String? = nil) async -> Bool {
        await run {
            if let setId {
                try await syncBeforeEditingWorkout(workoutId)
                let detail: WorkoutDetail
                do {
                    detail = try await api.saveSet(workoutId, exerciseId: exerciseId, setId: setId, requestId: requestId,
                                                   input: input, loggingContext: loggingContext, expectedRevision: expectedRevision)
                } catch APIError.rejected(409, let code) {
                    if let latest = try? await api.workout(workoutId) {
                        workout = latest
                        try await persistVerified { updateCachedWorkout(&$0, detail: latest) }
                    }
                    throw APIError.rejected(status: 409, code: code)
                }
                workout = detail
                try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
            } else {
                guard var state = eligibleOfflineState(), state.activeWorkout?.id == workoutId,
                      state.pendingFinishId != workoutId,
                      state.pending.count < 250 else { throw OfflineSyncError.workoutUnavailable }
                let isNew = !state.pending.contains { $0.id == requestId }
                if isNew {
                    guard let exercise = state.activeWorkout?.blocks.lazy.flatMap(\.exercises).first(where: { $0.id == exerciseId }),
                          let loggingContext else { throw WorkoutSyncIssue.missingContext }
                    state.pending.append(PendingWorkoutSet(id: requestId, workoutId: workoutId, exerciseId: exerciseId,
                                                           input: input, loggingContext: loggingContext, exerciseName: exercise.name))
                    try await writeOfflineState(state)
                }
                do {
                    try await flushPendingWorkoutChanges()
                } catch let error as URLError where error.permitsOfflineUse {
                    usingOfflineData = true
                }
                if isNew, let issue = pendingSets.first(where: { $0.id == requestId })?.syncIssue {
                    try await discardQueuedSet(requestId)
                    throw issue
                }
                if workout?.id == workoutId, workout?.finishedAt == nil {
                    restTimer.start(seconds: defaultRestSeconds)
                }
            }
        }
    }

    func removeExercise(workoutId: Int, entryId: Int) async {
        _ = await editWorkoutExercise(workoutId) { try await $0.removeExercise(workoutId: workoutId, entryId: entryId) }
    }

    func editWorkoutExercise(_ workoutId: Int, operation: (MobileAPI) async throws -> WorkoutDetail) async -> Bool {
        await run {
            try await syncBeforeEditingWorkout(workoutId)
            let updated = try await operation(api)
            workout = updated
            try await persistVerified { updateCachedWorkout(&$0, detail: updated) }
        }
    }

    func changeEquipment(workoutId: Int, entryId: Int, machineId: Int?) async -> Int? {
        var selectedEntryId: Int?
        let saved = await editWorkoutExercise(workoutId) {
            let result = try await $0.changeEquipment(workoutId: workoutId, entryId: entryId, machineId: machineId)
            selectedEntryId = result.workoutExerciseId
            return result.workout
        }
        return saved ? selectedEntryId : nil
    }

    func generateWarmups(workoutId: Int, exercise: WorkoutDetail.Exercise, weight: Double, requestId: UUID) async -> Bool {
        await run {
            try await syncBeforeEditingWorkout(workoutId)
            let updated = try await api.generateWarmups(workoutId: workoutId, entryId: exercise.id,
                weight: weight, requestId: requestId, loggingContext: exercise.loggingContext)
            workout = updated
            try await persistVerified { updateCachedWorkout(&$0, detail: updated) }
        }
    }

    func duplicateSet(workoutId: Int, exerciseId: Int, setId: Int, requestId: UUID) async -> Bool {
        await run {
            try await syncBeforeEditingWorkout(workoutId)
            let detail = try await api.duplicateSet(workoutId, exerciseId: exerciseId, setId: setId, requestId: requestId)
            workout = detail
            try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
            if detail.finishedAt == nil { restTimer.start(seconds: defaultRestSeconds) }
        }
    }

    func deleteSet(workoutId: Int, exerciseId: Int, setId: Int) async -> Bool {
        await run(waitForIdle: true) {
            try await syncBeforeEditingWorkout(workoutId)
            let detail = try await api.deleteSet(workoutId, exerciseId: exerciseId, setId: setId)
            workout = detail
            try await persistVerified { updateCachedWorkout(&$0, detail: detail) }
        }
    }

    func syncPendingWorkouts(retryConflicts: Bool = false) async {
        defer { reconcileWorkoutActivity() }
        guard !pendingSets.isEmpty || pendingFinishId != nil else { return }
        await run {
            do {
                try await flushPendingWorkoutChanges(retryConflicts: retryConflicts)
            } catch let error as URLError where error.permitsOfflineUse {
                usingOfflineData = true
            }
        }
    }

    func resumeWorkoutActivity(refreshWorkoutIndex: Bool) async {
        await syncPendingWorkouts()
        await refreshRestDefault()
        if let id = activityWorkoutID {
            if workout?.id == id {
                await loadWorkout(id)
            } else {
                await loadWorkouts()
            }
        } else if refreshWorkoutIndex, signedInAccountId != nil {
            await loadWorkouts()
        }
        await loadNotifications(quietly: true)
        await syncNativePushAuthorization()
    }

    func requestDiscard(_ id: UUID) async {
        await run { try await discardQueuedSet(id) }
    }

    func cancelQueuedFinish() async {
        await run {
            guard var state = offlineState else { return }
            state.pendingFinishId = nil
            state.pendingFinishIssue = nil
            try await writeOfflineState(state)
        }
    }

    private func discardQueuedSet(_ id: UUID) async throws {
        guard var state = offlineState else { return }
        state.pending.removeAll { $0.id == id }
        try await writeOfflineState(state)
    }

    private func openSession(_ profile: MobileProfile) async throws {
        guard let binding = try await api.offlineBinding() else { throw APIError.credentialStorage }
        let previous = try? await offlineStore.read()
        var state = OfflineWorkoutState(profile: profile, credentialBinding: binding, verifiedAt: .now)
        if let previous, previous.profile.id == profile.id { state = previous }
        state.profile = profile
        state.credentialBinding = binding
        state.verifiedAt = .now
        try await writeOfflineState(state)
        usingOfflineData = false
        await displaySession(profile)
        try await syncRestDefault()
    }

    private func displaySession(_ profile: MobileProfile) async {
        restTimer.accountAllowsAlerts = profile.restAlerts == true
        await restTimer.refreshAuthorization()
        screen = .signedIn(profile)
        if let pendingNativePushLink {
            self.pendingNativePushLink = nil
            Task { await receiveNativePush(pendingNativePushLink) }
        }
    }

    private func clearSession() {
        cancelWatchSignIn()
        workoutNeedingPhotoRefresh = nil
        usingOfflineData = false
        offlineState = nil
        pendingSets = []
        pendingFinishId = nil
        pendingFinishIssue = nil
        restTimer.clear()
        restTimer.accountAllowsAlerts = false
        notificationFeed = nil
        nativePushPreference = nil
        nativePushDeviceToken = nil
        nativePushSelection = nil
        nativePushStatus = nil
        pendingNativePushLink = nil
        if NativePushEnvironment.current != nil { UIApplication.shared.unregisterForRemoteNotifications() }
        dismissNativePushAlerts()
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(0) }
        workout = nil
        workouts = nil
        gyms.removeAll()
        screen = .signIn
    }

    private func eligibleOfflineState() -> OfflineWorkoutState? {
        guard let state = offlineState, case .signedIn(let profile) = screen, profile.id == state.profile.id,
              state.canRestore(binding: state.credentialBinding, at: .now) else { return nil }
        return state
    }

    private func writeOfflineState(_ state: OfflineWorkoutState) async throws {
        try await offlineStore.write(state)
        offlineState = state
        pendingSets = state.pending
        pendingFinishId = state.pendingFinishId
        pendingFinishIssue = state.pendingFinishIssue
    }

    private func persistVerified(_ update: (inout OfflineWorkoutState) -> Void) async throws {
        guard var state = offlineState, let binding = try await api.offlineBinding() else { throw APIError.credentialStorage }
        state.credentialBinding = binding
        state.verifiedAt = .now
        update(&state)
        try await writeOfflineState(state)
        usingOfflineData = false
    }

    private func updateCachedWorkout(_ state: inout OfflineWorkoutState, detail: WorkoutDetail) {
        var activeId = state.index?.activeId
        if detail.finishedAt == nil {
            state.activeWorkout = detail
            activeId = detail.id
        } else if state.activeWorkout?.id == detail.id {
            state.activeWorkout = nil
        }
        if detail.finishedAt != nil && activeId == detail.id { activeId = nil }
        let summary = WorkoutSummary(id: detail.id, gym: detail.gym, startedAt: detail.startedAt, finishedAt: detail.finishedAt)
        let history = [summary] + (state.index?.workouts ?? []).filter { $0.id != detail.id }
        state.index = WorkoutIndex(activeId: activeId, workouts: Array(history.sorted { $0.startedAt > $1.startedAt }.prefix(50)))
    }

    private func syncBeforeEditingWorkout(_ id: Int) async throws {
        try await flushPendingWorkoutChanges()
        guard !pendingSets.contains(where: { $0.workoutId == id }), pendingFinishId != id else {
            throw OfflineSyncError.pendingChanges
        }
    }

    private func recordSyncIssue(_ issue: WorkoutSyncIssue, forSet id: UUID) async throws {
        guard var state = offlineState, let index = state.pending.firstIndex(where: { $0.id == id }),
              state.pending[index].syncIssue != issue else { return }
        state.pending[index].syncIssue = issue
        try await writeOfflineState(state)
    }

    private func flushPendingWorkoutChanges(retryConflicts: Bool = false) async throws {
        var blockedWorkouts: Set<Int> = []
        for set in pendingSets {
            guard !blockedWorkouts.contains(set.workoutId) else { continue }
            if set.syncIssue != nil && !retryConflicts {
                blockedWorkouts.insert(set.workoutId)
                continue
            }
            guard let loggingContext = set.loggingContext else {
                try await recordSyncIssue(.missingContext, forSet: set.id)
                blockedWorkouts.insert(set.workoutId)
                continue
            }
            do {
                let detail = try await api.saveSet(set.workoutId, exerciseId: set.exerciseId, setId: nil,
                                                   requestId: set.id, input: set.input, loggingContext: loggingContext)
                try await persistVerified {
                    updateCachedWorkout(&$0, detail: detail)
                    $0.pending.removeAll { $0.id == set.id }
                }
                if workout?.id == set.workoutId { workout = detail }
            } catch let error as APIError {
                guard let issue = WorkoutSyncIssue(error) else { throw error }
                try await recordSyncIssue(issue, forSet: set.id)
                blockedWorkouts.insert(set.workoutId)
            }
        }

        guard let id = pendingFinishId, !blockedWorkouts.contains(id),
              pendingFinishIssue == nil || retryConflicts else { return }
        do {
            let detail = try await api.finish(id)
            try await persistVerified {
                updateCachedWorkout(&$0, detail: detail)
                $0.pendingFinishId = nil
                $0.pendingFinishIssue = nil
            }
            workouts = offlineState?.index
            if workout?.id == id { workout = detail }
        } catch let error as APIError {
            guard let issue = WorkoutSyncIssue(error), var state = offlineState else { throw error }
            state.pendingFinishIssue = issue
            try await writeOfflineState(state)
        }
    }

    @discardableResult
    func registrationAvailable() async -> Bool {
        (try? await api.accountCapabilities())?.registrationEnabled ?? false
    }

    func performPlanning<Result>(_ operation: (MobileAPI) async throws -> Result) async -> Result? {
        var result: Result?
        await run { result = try await operation(api) }
        return result
    }

    func removeLibraryRecord(_ operation: (MobileAPI) async throws -> Void) async -> Result<Void, APIError>? {
        await performPlanning { api in
            do {
                try await operation(api)
                return .success(())
            } catch let error as APIError {
                guard case .rejected(status: 409, code: _) = error else { throw error }
                return .failure(error)
            }
        }
    }

    func loadScreen<Result>(quietly: Bool = false, _ operation: (MobileAPI) async throws -> Result) async -> Result? {
        var result: Result?
        await run(waitForIdle: true, quietly: quietly) { result = try await operation(api) }
        return Task.isCancelled ? nil : result
    }

    func coachingStatus(_ id: Int) async -> CoachingStatus? {
        guard let account = signedInAccountId, !usingOfflineData else { return nil }
        let status = try? await api.coachingStatus(id)
        guard !Task.isCancelled, account == signedInAccountId, !usingOfflineData else { return nil }
        return status
    }

    func observeCoaching(_ workoutId: Int, onChange: () async -> Void) async throws {
        try await api.observeCoaching(workoutId, onChange: onChange)
    }

    func savePreferences(_ input: AccountPreferences) async -> AccountPreferences? {
        var result: AccountPreferences?
        await run {
            let updated = try await api.updatePreferences(input)
            let profile = try await api.profile()
            try await persistVerified {
                $0.profile = profile
                $0.pendingRestDefault = nil
            }
            await displaySession(profile)
            result = updated
        }
        return result
    }

    @discardableResult
    private func run(waitForIdle: Bool = false, quietly: Bool = false, _ operation: () async throws -> Void) async -> Bool {
        if waitForIdle {
            guard case let .signedIn(account) = screen else { return false }
            while busy && !Task.isCancelled {
                for await isBusy in $busy.values where !isBusy { break }
            }
            guard case let .signedIn(current) = screen, current.id == account.id else { return false }
        }
        guard !busy, !Task.isCancelled else { return false }
        busy = true
        if !quietly { error = nil }
        defer {
            busy = false
            reconcileWorkoutActivity()
        }

        do {
            try await operation()
            return true
        } catch is CancellationError {
            return false
        } catch let failure as URLError where failure.code == .cancelled {
            return false
        } catch let rejected as APIError where rejected.isUnauthorized {
            if case .signedIn = screen {
                try? await api.forget()
                clearSession()
                try? await offlineStore.clear()
            }
            error = rejected.localizedDescription
        } catch is URLError {
            if !quietly { error = "Couldn’t reach Haearn. Check your connection and try again." }
        } catch {
            if !quietly { self.error = error.localizedDescription }
        }
        return false
    }
}

struct AuthenticationScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var registrationEnabled = false
    @State private var action: MobileAccountAction?

    var body: some View {
        NavigationStack {
            Form {
                switch model.screen {
                case .verification(let id):
                    Section {
                        TextField("Verification code", text: $code)
                            .textContentType(.oneTimeCode)
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("verification-code")
                        Button("Verify and sign in") {
                            let submitted = code
                            code = ""
                            Task { await model.verify(id, code: submitted) }
                        }
                        .disabled(code.count != 8)
                        Button("Use a different email") {
                            code = ""
                            model.screen = .signIn
                        }
                    } header: {
                        Text("Check your email")
                    } footer: {
                        Text("If your details match an active Haearn account, you’ll receive an eight-digit code.")
                    }
                default:
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("email")
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .accessibilityIdentifier("password")
                    Button("Send sign-in code") {
                        let submitted = password
                        password = ""
                        Task { await model.challenge(email: email, password: submitted) }
                    }
                    .disabled(email.isEmpty || password.isEmpty)
                    Button("Forgot password?") { action = .recovery }
                    if registrationEnabled { Button("Create account") { action = .registration } }
                }
            }
            .navigationTitle("Haearn")
            .disabled(model.busy)
            .task { registrationEnabled = await model.registrationAvailable() }
            .sheet(item: $action) { item in MobileAccountForm(model: model, action: item) }
        }
    }
}

struct SignedInScreen: View {
    @ObservedObject var model: HaearnModel
    let profile: MobileProfile
    @State private var tab = Tab.workouts
    @State private var workoutPath: [Int] = []
    @State private var openingWorkoutLink = false

    private enum Tab { case workouts, planning, progress, alerts, account }

    var body: some View {
        TabView(selection: $tab) {
            WorkoutListScreen(model: model, path: $workoutPath)
                .tabItem { Label("Workouts", systemImage: "dumbbell") }.tag(Tab.workouts)
            PlanningScreen(model: model, weightUnit: PlanningWeightUnit(rawValue: profile.preferredUnit) ?? .kg)
                .tabItem { Label("Planning", systemImage: "calendar") }.tag(Tab.planning)
            BodyMetricsScreen(model: model)
                .tabItem { Label("Progress", systemImage: "chart.xyaxis.line") }.tag(Tab.progress)
            NotificationsScreen(model: model)
                .tabItem { Label("Alerts", systemImage: "bell") }.tag(Tab.alerts)
                .badge(model.notificationFeed?.unreadCount ?? 0)
            NavigationStack {
                Form {
                    LabeledContent("Name", value: profile.name)
                    LabeledContent("Weight unit", value: profile.preferredUnit)
                    NavigationLink("Preferences") { AccountPreferencesScreen(model: model) }
                    NavigationLink("Account security") { AccountSecurityScreen(model: model) }
                    NavigationLink("Training library") {
                        LibraryScreen(model: model) { id in
                            workoutPath = [id]
                            tab = .workouts
                        }
                    }
                    NavigationLink("Export data") { DataExportScreen(model: model) }
                    if profile.admin == true && !model.usingOfflineData {
                        NavigationLink("Administration") { AdministrationScreen(model: model, adminID: profile.id) }
                    }
                    if profile.restAlerts == true {
                        Button("Enable rest alerts") { Task { await model.enableRestAlerts() } }
                            .disabled(model.busy)
                    }
                    if NativePushEnvironment.current != nil {
                        Button(model.nativePushEnabled ? "Disable push on this iPhone" : "Enable push on this iPhone") {
                            Task { await model.setNativePushEnabled(!model.nativePushEnabled) }
                        }
                        .disabled(model.busy)
                        if let status = model.nativePushStatus {
                            Text(status).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button("Sign out", role: .destructive) { Task { await model.signOut() } }
                        .disabled(model.busy)
                }
                .navigationTitle("Account")
            }
            .tabItem { Label("Account", systemImage: "person.crop.circle") }.tag(Tab.account)
        }
        .onChange(of: model.workoutLinkPending, initial: true) { _, pending in
            if pending { openLinkedWorkout() }
        }
        .onChange(of: model.activeWorkoutID) { _, _ in openLinkedWorkout() }
        .onChange(of: model.nativePushSelection?.id, initial: true) { _, id in
            if id != nil { tab = .alerts }
        }
        .onChange(of: model.busy) { _, busy in
            if !busy { openLinkedWorkout() }
        }
    }

    private func openLinkedWorkout() {
        guard model.workoutLinkPending else { return }
        tab = .workouts
        guard !model.busy, !openingWorkoutLink else { return }
        guard let id = model.activeWorkoutID else {
            if model.workouts != nil { model.consumeWorkoutLink() }
            return
        }
        openingWorkoutLink = true
        Task {
            defer { openingWorkoutLink = false }
            guard !model.busy else { return }
            if model.workout?.id != id { await model.loadWorkout(id) }
            guard model.activeWorkoutID == id else {
                model.consumeWorkoutLink()
                return
            }
            workoutPath = [id]
            model.consumeWorkoutLink()
        }
    }
}

struct WorkoutListScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var choosingGym = false
    @State private var addingGym = false
    @Binding var path: [Int]

    var body: some View {
        NavigationStack(path: $path) {
            List {
                NavigationLink {
                    TrainingDashboardScreen(model: model, openWorkout: showWorkout)
                } label: {
                    Label("Training dashboard", systemImage: "chart.bar.xaxis")
                }
                Section("Training") {
                    if model.workouts == nil && model.busy {
                        ProgressView("Loading workouts")
                    } else if let active = model.workouts?.activeId {
                        NavigationLink(value: active) { Label("Continue workout", systemImage: "play.circle") }
                            .accessibilityIdentifier("active-workout-\(active)")
                    } else {
                        Button("Start workout", systemImage: "plus.circle") {
                            Task { choosingGym = await model.loadGyms() }
                        }
                        .disabled(model.workouts == nil || model.busy)
                    }
                }
                if !model.pendingSets.isEmpty || model.pendingFinishId != nil {
                    Section("Workout sync") {
                        NavigationLink("Review pending changes") { PendingWorkoutChangesScreen(model: model) }
                    }
                }
                Section("Recent workouts") {
                    NavigationLink("Workout history and calendar") {
                        WorkoutHistoryScreen(model: model, openWorkout: showWorkout)
                    }
                    ForEach(model.workouts?.workouts ?? []) { workout in
                        NavigationLink(value: workout.id) {
                            VStack(alignment: .leading) {
                                Text(workout.gym)
                                Text(workout.startedAt, format: .dateTime.day().month().year())
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("recent-workout-\(workout.id)")
                    }
                }
            }
            .navigationTitle("Workouts")
            .navigationDestination(for: Int.self) { id in
                WorkoutScreen(model: model, id: id, openWorkout: showWorkout)
            }
            .refreshable { await model.loadWorkouts() }
            .task {
                await model.loadWorkouts()
                if !model.usingOfflineData { await model.loadNotifications() }
            }
            .onChange(of: path) { previous, current in
                if !previous.isEmpty && current.isEmpty {
                    Task { await model.loadWorkouts() }
                }
            }
            .sheet(isPresented: $choosingGym) {
                NavigationStack {
                    let preferredGym = model.gyms.first(where: { $0.default })
                    List {
                        if let preferredGym {
                            Section("Default gym") {
                                workoutGymChoice(preferredGym)
                                    .accessibilityIdentifier("workout-default-gym")
                            }
                        }
                        Section {
                            Button("New gym", systemImage: "plus.circle") { addingGym = true }
                        }
                        let otherGyms = model.gyms.filter { !$0.default }
                        if !otherGyms.isEmpty {
                            Section(preferredGym == nil ? "Your gyms" : "Other gyms") {
                                ForEach(otherGyms) { gym in
                                    workoutGymChoice(gym)
                                }
                            }
                        }
                    }
                    .disabled(model.busy)
                    .sheet(isPresented: $addingGym) {
                        GymEditor(model: model, record: nil) { gym in
                            model.gyms.insert(gym, at: 0)
                        }
                    }
                    .navigationTitle("Choose gym")
                    .toolbar { Button("Cancel") { choosingGym = false } }
                }
            }
        }
    }

    private func workoutGymChoice(_ gym: GymRecord) -> some View {
        Button(gym.name) {
            Task {
                if let id = await model.start(gymId: gym.id) {
                    choosingGym = false
                    path.append(id)
                }
            }
        }
    }

    private func showWorkout(_ id: Int) {
        path = [id]
    }
}

private struct PendingWorkoutChangesScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var removal: Removal?

    private enum Removal {
        case set(UUID), finish
    }

    var body: some View {
        List {
            if !model.pendingSets.isEmpty {
                Section {
                    ForEach(model.pendingSets) { set in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(set.exerciseName ?? "Exercise").font(.headline)
                            Text("Workout #\(set.workoutId)").font(.caption).foregroundStyle(.secondary)
                            if !set.summary.isEmpty { Text(set.summary) }
                            if let issue = set.syncIssue {
                                Label(issue.localizedDescription, systemImage: "exclamationmark.circle")
                                    .font(.subheadline).foregroundStyle(.orange)
                            }
                            Button("Discard set", role: .destructive) { removal = .set(set.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                } header: {
                    Text("Pending sets")
                } footer: {
                    if model.pendingSets.contains(where: { $0.syncIssue != nil }) {
                        Text("Later sets in the same workout wait until you resolve the first issue.")
                    }
                }
            }
            if let id = model.pendingFinishId {
                Section("Workout completion") {
                    Text("Finish workout #\(id)")
                    if let issue = model.pendingFinishIssue {
                        Label(issue.localizedDescription, systemImage: "exclamationmark.circle")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    Button("Cancel queued finish", role: .destructive) { removal = .finish }
                }
            }
            if model.pendingSets.isEmpty && model.pendingFinishId == nil {
                ContentUnavailableView("No pending workout changes", systemImage: "checkmark.circle")
            } else {
                Section {
                    Button("Sync now", systemImage: "arrow.clockwise") {
                        Task { await model.syncPendingWorkouts(retryConflicts: true) }
                    }
                }
            }
        }
        .navigationTitle("Pending workout changes")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.busy)
        .alert("Discard pending change?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { action in
            Button("Keep queued", role: .cancel) {}
            Button("Discard", role: .destructive) {
                Task {
                    switch action {
                    case .set(let id): await model.requestDiscard(id)
                    case .finish: await model.cancelQueuedFinish()
                    }
                }
            }
        }
    }
}

struct WorkoutScreen: View {
    @ObservedObject var model: HaearnModel
    let id: Int
    let openWorkout: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var exercisePicker: ExercisePicker.Purpose?
    @State private var moveExercise: WorkoutDetail.Exercise?
    @State private var confirmingFinish = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editMode: EditMode = .inactive
    @State private var exerciseToRemove: WorkoutDetail.Exercise?
    @State private var confirmingFinishCancellation = false
    @State private var sharing: SharePreview?
    @State private var savingTemplate = false
    @State private var editingNotes = false
    @State private var editingTimes = false
    @State private var changingGym = false
    @State private var reordering = false
    @State private var confirmingDeletion = false
    @State private var confirmingRepeat = false
    @State private var confirmingContinue = false

    var body: some View {
        let navigation = screenContent
            .navigationTitle("Workout")
            .toolbar { workoutToolbar }
            .task(id: id) { await model.loadWorkoutSummary(id) }
        let withDialogs = sessionConfirmations(loggingConfirmations(navigation))
        return shareAndExerciseSheets(workoutEditingSheets(withDialogs))
    }

    @ViewBuilder
    private var screenContent: some View {
        if let workout = model.workout, workout.id == id {
            workoutList(workout)
        } else {
            ContentUnavailableView {
                Label("Workout", systemImage: "dumbbell")
            } actions: {
                Button("Load workout") { Task { await model.loadWorkout(id) } }
                    .disabled(model.busy)
            }
        }
    }

    private func workoutList(_ workout: WorkoutDetail) -> some View {
        let exerciseGroups = workout.blocks.map { $0.exercises.map(\.id) }
        let animation = reduceMotion ? nil : Animation.spring(response: 0.34, dampingFraction: 0.82)
        return List {
            overview(workout)
            programSection(workout.programSession)
            pendingSection(workout: workout)
            completedActions(workout)
            exerciseSections(workout)
            editingActions(workout)
        }
        .disabled(model.busy)
        .animation(animation, value: exerciseGroups)
        .refreshable { await model.loadWorkout(id) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if workout.finishedAt == nil && model.pendingFinishId != workout.id {
                RestTimerDock(model: model)
            }
        }
    }

    private func loggingConfirmations(_ content: some View) -> some View {
        content
        .confirmationDialog("Finish this workout?", isPresented: $confirmingFinish, titleVisibility: .visible) {
            Button("Finish workout", role: .destructive) { Task { await model.finish(id) } }
                .accessibilityIdentifier("confirm-finish-workout")
        }
        .alert("Remove exercise?", isPresented: Binding(
            get: { exerciseToRemove != nil },
            set: { if !$0 { exerciseToRemove = nil } }
        ), presenting: exerciseToRemove) { exercise in
            Button("Cancel", role: .cancel) {}
            Button("Remove exercise", role: .destructive) {
                Task {
                    await model.removeExercise(workoutId: id, entryId: exercise.id)
                    if model.workout?.blocks.allSatisfy({ $0.exercises.isEmpty }) == true {
                        editMode = .inactive
                    }
                }
            }
        } message: { exercise in
            Text("This removes \(exercise.name) and all its sets from this workout.")
        }
        .alert("Cancel the queued finish?", isPresented: $confirmingFinishCancellation) {
            Button("Keep queued", role: .cancel) {}
            Button("Cancel finish", role: .destructive) {
                Task { await model.cancelQueuedFinish() }
            }
        }
    }

    private func sessionConfirmations(_ content: some View) -> some View {
        content
        .alert("Delete this workout and all its sets?", isPresented: $confirmingDeletion) {
            Button("Cancel", role: .cancel) {}
            Button("Delete workout", role: .destructive) {
                Task { if await model.removeWorkout(id) { dismiss() } }
            }
        }
        .confirmationDialog("Repeat the exercises from this workout?", isPresented: $confirmingRepeat, titleVisibility: .visible) {
            Button("Repeat workout") {
                Task {
                    if let next = await model.changeWorkout({ try await $0.repeatWorkout(id) }) { openWorkout(next) }
                }
            }
        }
        .confirmationDialog("Resume this completed workout?", isPresented: $confirmingContinue, titleVisibility: .visible) {
            Button("Resume workout") {
                Task { _ = await model.changeWorkout { try await $0.continueWorkout(id) } }
            }
        }
    }

    private func workoutEditingSheets(_ content: some View) -> some View {
        content
        .sheet(isPresented: $changingGym) {
            NavigationStack {
                List(model.gyms) { gym in
                    Button(gym.name) {
                        Task {
                            if await model.changeWorkout({ try await $0.changeWorkoutGym(id, gymId: gym.id) }) != nil {
                                changingGym = false
                            }
                        }
                    }
                    .disabled(model.busy)
                }
                .navigationTitle("Change workout gym")
                .toolbar { Button("Cancel") { changingGym = false }.disabled(model.busy) }
            }
        }
        .sheet(isPresented: $reordering) {
            if let workout = model.workout, workout.id == id {
                WorkoutOrderScreen(model: model, workoutId: id, blocks: workout.blocks)
            }
        }
        .sheet(isPresented: $editingNotes) {
            WorkoutNotesScreen(model: model, workoutId: id, notes: model.workout?.notes ?? "")
        }
        .sheet(isPresented: $editingTimes) {
            if let workout = model.workout, workout.id == id {
                WorkoutTimesScreen(model: model, workout: workout)
            }
        }
    }

    private func shareAndExerciseSheets(_ content: some View) -> some View {
        content
        .sheet(item: $exercisePicker) { purpose in
            ExercisePicker(model: model, workoutId: id, purpose: purpose)
        }
        .sheet(item: $moveExercise) { exercise in
            if let workout = model.workout, workout.id == id {
                MoveWorkoutExerciseScreen(model: model, workout: workout, exercise: exercise)
            }
        }
        .environment(\.editMode, $editMode)
        .sheet(isPresented: $savingTemplate) { SaveWorkoutTemplateScreen(model: model, workoutId: id) }
        .sheet(item: $sharing) { preview in
            NavigationStack {
                ScrollView { Text(preview.text).textSelection(.enabled).padding() }
                    .navigationTitle("Share workout")
                    .toolbar { ShareLink(item: preview.text) }
            }
        }
    }

    @ToolbarContentBuilder
    private var workoutToolbar: some ToolbarContent {
        if let workout = model.workout, workout.id == id {
            ToolbarItemGroup(placement: .primaryAction) {
                if workout.finishedAt != nil {
                    Button("Share workout", systemImage: "square.and.arrow.up", action: shareWorkout)
                        .labelStyle(.iconOnly)
                        .disabled(model.busy)
                } else if model.pendingFinishId != id {
                    if !editMode.isEditing {
                        Button("Add exercise", systemImage: "plus") { openExercises() }
                            .labelStyle(.iconOnly)
                            .accessibilityLabel("Add exercise")
                            .disabled(model.busy)
                    }
                    if workout.blocks.contains(where: { !$0.exercises.isEmpty }) {
                        Button(editMode.isEditing ? "Done editing" : "Edit exercises",
                               systemImage: editMode.isEditing ? "checkmark" : "pencil",
                               action: toggleExerciseEditing)
                            .labelStyle(.iconOnly)
                            .disabled(model.busy)
                    }
                    if !editMode.isEditing {
                        Button("Finish workout", systemImage: "flag.checkered") { confirmingFinish = true }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("finish-workout")
                            .disabled(model.busy)
                    }
                }
            }
        }
    }

    private func shareWorkout() {
        Task {
            if let text = await model.loadShareText(id) { sharing = SharePreview(text: text) }
        }
    }

    private func toggleExerciseEditing() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            editMode = editMode.isEditing ? .inactive : .active
        }
    }

    @ViewBuilder
    private func overview(_ workout: WorkoutDetail) -> some View {
        Section {
            workoutOverviewCard(workout)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        if workout.finishedAt == nil && model.pendingFinishId != workout.id {
            Section {
                WorkoutLiveActivityControl(activity: model.workoutActivity)
            }
        }
    }

    private func workoutOverviewCard(_ workout: WorkoutDetail) -> some View {
        let exercises = workout.blocks.flatMap(\.exercises)
        let workingSets = exercises.flatMap(\.sets).filter { !$0.isWarmup }.count
        let completed = workout.finishedAt != nil
        let accent: Color = completed ? .mint : .orange
        let shape = RoundedRectangle(cornerRadius: 28)
        let statsLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return VStack(alignment: .leading, spacing: 17) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: completed ? "checkmark.circle.fill" : "circle.fill")
                        .accessibilityHidden(true)
                    Text(completed ? "Completed" : "In progress")
                        .accessibilityIdentifier("workout-status")
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                Text(workout.gym)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .foregroundStyle(.primary)
                Text(workout.startedAt, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            statsLayout {
                workoutStat("\(exercises.count)", label: "Exercises")
                workoutStat("\(workingSets)", label: "Working sets")
                if let finished = workout.finishedAt {
                    let duration = Duration.seconds(max(0, Int(finished.timeIntervalSince(workout.startedAt))))
                    workoutStat(duration.formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)), label: "Duration")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background {
            shape.fill(.regularMaterial)
                .overlay {
                    shape.fill(RadialGradient(colors: [accent.opacity(0.24), .clear], center: .topLeading,
                                              startRadius: 0, endRadius: 290))
                }
        }
        .overlay { shape.strokeBorder(accent.opacity(0.25)) }
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84), value: completed)
    }

    private func workoutStat(_ value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: value)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func programSection(_ session: WorkoutDetail.ProgramSession?) -> some View {
        if let session {
            Section("Program session") {
                Text(session.name)
                LabeledContent("Program", value: session.program)
                LabeledContent("Scheduled for", value: session.scheduledOn)
                if let score = session.adherenceScore {
                    LabeledContent("Adherence", value: "\(score)%")
                }
            }
        }
    }

    @ViewBuilder
    private func completedActions(_ workout: WorkoutDetail) -> some View {
        if workout.finishedAt != nil {
            Section {
                WorkoutCoachingLink(model: model, workout: workout)
                    .id(workout.id)
                Button("Save as template", systemImage: "doc.on.doc") { savingTemplate = true }
                if model.activeWorkoutID == nil {
                    Button("Repeat workout", systemImage: "repeat") { confirmingRepeat = true }
                    if workout.canContinue == true {
                        Button("Resume workout", systemImage: "play.circle") { confirmingContinue = true }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func exerciseSections(_ workout: WorkoutDetail) -> some View {
        let logging = workout.finishedAt == nil && model.pendingFinishId != workout.id
        ForEach(Array(workout.blocks.enumerated()), id: \.element.id) { index, block in
            Section {
                ForEach(block.exercises) { exercise in
                    if logging && editMode.isEditing && workout.supportsExerciseEditing == true {
                        HStack {
                            exerciseSummary(exercise)
                            Spacer(minLength: 8)
                            Menu {
                                Button("Replace exercise", systemImage: "arrow.triangle.swap") {
                                    openExercisePicker(.replace(exercise))
                                }
                                if workout.blocks.count > 1 || block.exercises.count > 1 {
                                    Button("Move exercise", systemImage: "arrow.up.arrow.down") { moveExercise = exercise }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                                    .font(.title3)
                                    .frame(minWidth: 44, minHeight: 44)
                            }
                            .accessibilityLabel("Actions for \(exercise.name)")
                            .accessibilityIdentifier("workout-exercise-actions-\(exercise.id)")
                            .buttonStyle(.borderless)
                        }
                    } else {
                        NavigationLink {
                            WorkoutExerciseScreen(model: model, workoutId: id, exerciseId: exercise.id, openWorkout: openWorkout)
                        } label: {
                            exerciseSummary(exercise)
                        }
                        .accessibilityIdentifier("workout-exercise")
                    }
                }
                .onDelete(perform: logging ? { offsets in
                    if let index = offsets.first { exerciseToRemove = block.exercises[index] }
                } : nil)
                if logging && !editMode.isEditing {
                    Button("Add to superset", systemImage: "plus") { openExercises(blockId: block.id) }
                }
            } header: {
                if block.exercises.count > 1 { Text("Superset \(index + 1)") }
            }
        }
        if logging && !editMode.isEditing && workout.blocks.count > 1 {
            Section {
                Button("Reorder exercises", systemImage: "arrow.up.arrow.down") { reordering = true }
            }
        }
    }

    @ViewBuilder
    private func editingActions(_ workout: WorkoutDetail) -> some View {
        if !editMode.isEditing {
            Section("Workout notes") {
                if let notes = workout.notes { Text(notes) }
                Button(workout.notes == nil ? "Add workout notes" : "Edit workout notes",
                       systemImage: "square.and.pencil") { editingNotes = true }
            }
            Section {
                Button("Edit workout times", systemImage: "calendar.badge.clock") { editingTimes = true }
                    .disabled(model.usingOfflineData || model.pendingFinishId == id)
                Button("Change workout gym", systemImage: "building") {
                    Task { changingGym = await model.loadGyms() }
                }
                Button("Delete workout", role: .destructive) { confirmingDeletion = true }
                    .disabled(model.pendingFinishId == id || model.pendingSets.contains { $0.workoutId == id })
            }
        }
    }

    @ViewBuilder
    private func pendingSection(workout: WorkoutDetail) -> some View {
        let pending = model.pendingSets.filter { $0.workoutId == workout.id }
        let finishing = model.pendingFinishId == workout.id
        if model.usingOfflineData || !pending.isEmpty || finishing {
            Section("Workout sync") {
                if model.usingOfflineData {
                    Label("Offline", systemImage: "wifi.slash")
                }
                if finishing {
                    Label("Finish pending", systemImage: "clock")
                    Button("Cancel queued finish", role: .destructive) { confirmingFinishCancellation = true }
                }
                if !pending.isEmpty || finishing {
                    NavigationLink("Review pending changes") { PendingWorkoutChangesScreen(model: model) }
                }
            }
        }
    }

    private func exerciseSummary(_ exercise: WorkoutDetail.Exercise) -> some View {
        let warmups = exercise.sets.filter(\.isWarmup).count
        let working = exercise.workingSetCount
        let prescribedProgress = exercise.prescriptionWorkingSetCount ?? working
        let workingSummary = exercise.prescription.map { "\(prescribedProgress) of \($0.sets) working" } ?? "\(working) working"
        let pending = model.pendingSets.filter { $0.workoutId == id && $0.exerciseId == exercise.id }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 12) {
                if !model.usingOfflineData, let machineId = exercise.loggingContext?.machineId,
                   let photoId = exercise.previewPhotoId {
                    EquipmentThumbnail(model: model, machineId: machineId, photoId: photoId)
                        .id(photoId)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(exercise.name).font(.headline)
                    if let machine = exercise.machine {
                        Text(machine).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let variations = exercise.variationSummary {
                        Text(variations).font(.caption).foregroundStyle(.secondary)
                    }
                    if exercise.sets.isEmpty && pending.isEmpty && exercise.prescription == nil {
                        Text("No sets yet").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(warmups > 0 ? "\(workingSummary) · \(warmups) warm-up" : workingSummary)
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: prescribedProgress)
                    }
                }
            }
            if let setup = exercise.equipmentSetup, !setup.isEmpty {
                Label(setup, systemImage: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                setRecap(set, number: index + 1, unit: exercise.unit)
            }
            ForEach(Array(pending.enumerated()), id: \.element.id) { index, entry in
                recapRow("Set \(exercise.sets.count + index + 1)",
                         value: entry.summary, qualifier: entry.syncIssue == nil ? "Pending" : "Needs review")
            }
        }
        .padding(.vertical, 7)
    }

    private func setRecap(_ set: WorkoutDetail.LoggedSet, number: Int, unit: String) -> some View {
        let weight = set.weight.map { "\($0.formatted()) \(unit)" }
        var performance: [String] = []
        if let weight { performance.append(weight) }
        if let reps = set.reps { performance.append("\(reps) reps") }
        if let seconds = set.seconds { performance.append("\(seconds) sec") }
        if let meters = set.meters { performance.append("\(meters.formatted()) m") }

        var qualifiers: [String] = []
        if set.isWarmup { qualifiers.append("Warm-up") }
        if set.details?.isAmrap == true { qualifiers.append("AMRAP") }
        if let rpe = set.details?.rpe { qualifiers.append("RPE \(rpe.formatted())") }
        if let rir = set.details?.rir { qualifiers.append("RIR \(rir)") }
        return recapRow("Set \(number)", value: performance.joined(separator: " · "), qualifier: qualifiers.joined(separator: " · "))
    }

    private func recapRow(_ title: String, value: String, qualifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.primary.opacity(0.065), in: Capsule())
            VStack(alignment: .leading, spacing: 2) {
                if !value.isEmpty { Text(value).foregroundStyle(.primary) }
                if !qualifier.isEmpty { Text(qualifier).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("summary-set")
    }

    private func openExercises(blockId: Int? = nil) {
        openExercisePicker(.add(blockId: blockId))
    }

    private func openExercisePicker(_ purpose: ExercisePicker.Purpose) {
        exercisePicker = purpose
    }
}

private struct MoveWorkoutExerciseScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workout: WorkoutDetail
    let exercise: WorkoutDetail.Exercise

    var body: some View {
        NavigationStack {
            List {
                Section(exercise.name) {
                    ForEach(Array(workout.blocks.enumerated()), id: \.element.id) { index, block in
                        if !block.exercises.contains(where: { $0.id == exercise.id }) {
                            Button {
                                move(to: block.id)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Block \(index + 1)").font(.headline)
                                    Text(block.exercises.map(\.name).joined(separator: " + "))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        } else if block.exercises.count > 1 {
                            Button("Move to its own block", systemImage: "square.split.2x1") { move(to: nil) }
                        }
                    }
                }
            }
            .navigationTitle("Move exercise")
            .disabled(model.busy)
            .toolbar { Button("Cancel") { dismiss() }.disabled(model.busy) }
        }
    }

    private func move(to blockId: Int?) {
        Task {
            let updated = await model.editWorkoutExercise(workout.id) {
                try await $0.moveExercise(workoutId: workout.id, entryId: exercise.id, targetBlockId: blockId)
            }
            if updated { dismiss() }
        }
    }
}

private struct WorkoutOrderScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    @State var blocks: [WorkoutDetail.Block]

    var body: some View {
        NavigationStack {
            List {
                ForEach(blocks) { block in
                    Text(block.exercises.map(\.name).joined(separator: " + "))
                }
                .onMove { source, destination in blocks.move(fromOffsets: source, toOffset: destination) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.changeWorkout({ try await $0.reorderWorkout(workoutId, blockIds: blocks.map(\.id)) }) != nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(model.busy)
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
    }
}

private struct WorkoutTimesScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let isCompleted: Bool
    @State private var start: Date
    @State private var end: Date

    init(model: HaearnModel, workout: WorkoutDetail) {
        self.model = model
        workoutId = workout.id
        isCompleted = workout.finishedAt != nil
        _start = State(initialValue: workout.startedAt)
        _end = State(initialValue: workout.finishedAt ?? workout.startedAt)
    }

    private var error: String? {
        if start > .now || (isCompleted && end > .now) { return "Workout times must be in the past." }
        if isCompleted && end < start { return "End time must be at or after the start time." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Start time", selection: $start)
                        .accessibilityIdentifier("workout-start-time")
                    if isCompleted {
                        DatePicker("End time", selection: $end)
                            .accessibilityIdentifier("workout-end-time")
                    }
                } footer: {
                    if let error { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Workout times")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(model.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.changeWorkout({
                                try await $0.correctWorkoutTimes(workoutId, startedAt: start,
                                                                finishedAt: isCompleted ? end : nil)
                            }) != nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(model.busy || error != nil)
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
    }
}

private struct WorkoutNotesScreen: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    @State var notes: String

    var body: some View {
        NavigationStack {
            Form {
                TextField("Notes", text: $notes, axis: .vertical)
                    .lineLimit(5...12)
                if notes.count > 10_000 { Text("Notes must be 10,000 characters or fewer.") }
            }
            .navigationTitle("Workout notes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.changeWorkout({ try await $0.updateWorkoutNotes(workoutId, notes: notes) }) != nil {
                                dismiss()
                            }
                        }
                    }
                    .disabled(model.busy || notes.count > 10_000)
                }
            }
        }
    }
}

private struct SharePreview: Identifiable {
    let id = UUID()
    let text: String
}

struct ExerciseNotesEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let exercise: WorkoutDetail.Exercise
    @State private var session = ""
    @State private var persistent = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Session notes") {
                    TextField("Session notes", text: $session, axis: .vertical).lineLimit(3...6)
                }
                Section("Setup notes for future workouts") {
                    TextField("Setup notes", text: $persistent, axis: .vertical).lineLimit(3...6)
                }
            }
            .navigationTitle(exercise.name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            if await model.saveNotes(workoutId: workoutId, exerciseId: exercise.id,
                                                     session: session, persistent: persistent) { dismiss() }
                        }
                    }
                    .disabled(model.busy)
                }
            }
        }
        .onAppear {
            session = exercise.sessionNotes ?? ""
            persistent = exercise.persistentNotes ?? ""
        }
    }
}

struct ExercisePicker: View {
    enum Purpose: Identifiable {
        case add(blockId: Int?)
        case replace(WorkoutDetail.Exercise)
        case changeEquipment(WorkoutDetail.Exercise, CatalogItem)

        var id: String {
            switch self {
            case .add(let blockId): "add-\(blockId ?? 0)"
            case .replace(let exercise): "replace-\(exercise.id)"
            case .changeEquipment(let exercise, _): "equipment-\(exercise.id)"
            }
        }

        var title: String {
            switch self {
            case .add: "Choose exercise"
            case .replace: "Replace exercise"
            case .changeEquipment: "Change equipment"
            }
        }

        var action: String {
            switch self {
            case .add: "Add to workout"
            case .replace: "Save replacement"
            case .changeEquipment: "Save equipment"
            }
        }

        var choosingExercise: Bool {
            if case .changeEquipment = self { return false }
            return true
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let workoutId: Int
    let purpose: Purpose
    let onEquipmentChanged: ((Int) -> Void)?
    @State private var search = ""
    @State private var exercise: CatalogItem?
    @State private var selectedEquipment: WorkoutEquipment?
    @State private var equipment: [WorkoutEquipment]?
    @State private var lookedUpEquipment = false
    @State private var saving = false
    @State private var catalogEditor: CatalogEditor?

    init(model: HaearnModel, workoutId: Int, purpose: Purpose, onEquipmentChanged: ((Int) -> Void)? = nil) {
        self.model = model
        self.workoutId = workoutId
        self.purpose = purpose
        self.onEquipmentChanged = onEquipmentChanged
        if case .changeEquipment(let entry, _) = purpose,
           let id = entry.loggingContext?.machineId, let name = entry.machine {
            _selectedEquipment = State(initialValue: WorkoutEquipment(id: id, name: name, recentRank: nil))
        }
    }

    private var chosenExercise: CatalogItem? {
        if case .changeEquipment(_, let item) = purpose { return item }
        return exercise
    }

    private var canSaveEquipment: Bool {
        if case .changeEquipment(let entry, _) = purpose {
            return lookedUpEquipment && equipment != nil && selectedEquipment?.id != entry.loggingContext?.machineId
        }
        return true
    }

    private enum CatalogEditor: Identifiable {
        case exercise
        case equipment(CatalogItem)

        var id: String {
            switch self {
            case .exercise: "exercise"
            case .equipment(let gym): "equipment-\(gym.id)"
            }
        }
    }

    private var equipmentGym: CatalogItem? {
        guard let workout = model.workout, workout.id == workoutId, workout.finishedAt == nil,
              let id = workout.gymId, !model.usingOfflineData else { return nil }
        return CatalogItem(id: id, name: workout.gym)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let exercise = chosenExercise {
                    Form {
                        WorkoutEquipmentOptions(model: model, purpose: purpose, exercise: exercise,
                                                equipment: equipment, loading: !lookedUpEquipment,
                                                selected: $selectedEquipment) { await loadEquipment(for: exercise) }
                        Section {
                            if let gym = equipmentGym {
                                Button("New equipment", systemImage: "plus.circle") {
                                    catalogEditor = .equipment(gym)
                                }
                                .accessibilityIdentifier("workout-new-equipment")
                                .disabled(model.busy)
                            }
                            if purpose.choosingExercise {
                                Button("Choose another exercise", systemImage: "arrow.left") {
                                    self.exercise = nil
                                    selectedEquipment = nil
                                    equipment = nil
                                    lookedUpEquipment = false
                                }
                            }
                        }
                    }
                    .disabled(saving)
                    .task(id: exercise.id) {
                        if !lookedUpEquipment { await loadEquipment(for: exercise) }
                    }
                } else {
                    ExerciseSearchResults(model: model, search: $search, createExercise: {
                        catalogEditor = .exercise
                    }) { exercise = $0 }
                }
            }
            .navigationTitle(purpose.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.disabled(saving)
                }
                if let exercise = chosenExercise {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(purpose.action, systemImage: "checkmark") {
                            saving = true
                            Task {
                                await submit(exercise, machineId: selectedEquipment?.id)
                                saving = false
                            }
                        }
                        .labelStyle(.iconOnly)
                        .accessibilityLabel(purpose.action)
                        .disabled(saving || model.busy || !canSaveEquipment)
                    }
                }
            }
        }
        .sheet(item: $catalogEditor) { editor in
            switch editor {
            case .exercise:
                ExerciseLibraryEditor(model: model, record: nil, onChange: { record in
                    if let record { exercise = CatalogItem(id: record.id, name: record.name) }
                })
            case .equipment(let gym):
                MachineEditor(model: model, gymId: gym.id, machine: nil, gymName: gym.name, onChange: { machine in
                    guard let machine, let exercise = chosenExercise, equipmentGym?.id == gym.id else { return }
                    selectedEquipment = WorkoutEquipment(id: machine.id, name: machine.name, recentRank: nil)
                    await loadEquipment(for: exercise)
                })
            }
        }
    }

    private func loadEquipment(for exercise: CatalogItem) async {
        lookedUpEquipment = false
        let items = await model.loadScreen(quietly: true) { try await $0.equipment(workoutId, exerciseId: exercise.id) }
        guard !Task.isCancelled, chosenExercise?.id == exercise.id else { return }
        equipment = items
        lookedUpEquipment = true
    }

    private func submit(_ exercise: CatalogItem, machineId: Int?) async {
        let saved: Bool
        switch purpose {
        case .add(let blockId):
            saved = await model.addExercise(workoutId: workoutId, exerciseId: exercise.id, machineId: machineId, blockId: blockId)
        case .replace(let previous):
            saved = await model.editWorkoutExercise(workoutId) {
                try await $0.replaceExercise(workoutId: workoutId, entryId: previous.id,
                                             exerciseId: exercise.id, machineId: machineId)
            }
        case .changeEquipment(let entry, _):
            guard let selected = await model.changeEquipment(workoutId: workoutId, entryId: entry.id, machineId: machineId) else { return }
            onEquipmentChanged?(selected)
            saved = true
        }
        if saved { dismiss() }
    }
}


struct ExerciseSearchResults: View {
    @ObservedObject var model: HaearnModel
    @Binding var search: String
    var createExercise: (() -> Void)? = nil
    let select: (CatalogItem) -> Void

    @FocusState private var searchFocused: Bool
    @State private var results: [CatalogItem]?
    @State private var finishedQuery: String?
    @State private var retry = 0

    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let request = SearchRequest(query: query, retry: retry)
        Form {
            Section {
                TextField("Find exercise", text: $search)
                    .focused($searchFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let createExercise, !model.usingOfflineData {
                    Button("New exercise", systemImage: "plus.circle") {
                        searchFocused = false
                        createExercise()
                    }
                    .accessibilityIdentifier("workout-new-exercise")
                    .disabled(model.busy)
                }
            }
            Section {
                if finishedQuery != request.query {
                    ProgressView("Finding exercises")
                } else if let results {
                    if results.isEmpty { Text("No matching exercises").foregroundStyle(.secondary) }
                    ForEach(results) { item in
                        Button(item.name) {
                            searchFocused = false
                            select(item)
                        }
                    }
                } else {
                    Button("Retry exercise search", systemImage: "arrow.clockwise") { retry += 1 }
                }
            }
        }
        .task(id: request) {
            finishedQuery = nil
            if !request.query.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled, request.query == query else { return }
            let matches = await model.loadScreen(quietly: true) { try await $0.exercises(search: request.query) }
            guard !Task.isCancelled, request.query == query else { return }
            results = matches
            finishedQuery = request.query
        }
    }

    private struct SearchRequest: Equatable {
        let query: String
        let retry: Int
    }
}

private struct WorkoutEquipmentOptions: View {
    @ObservedObject var model: HaearnModel
    let purpose: ExercisePicker.Purpose
    let exercise: CatalogItem
    let equipment: [WorkoutEquipment]?
    let loading: Bool
    @Binding var selected: WorkoutEquipment?
    let retry: () async -> Void

    private var recent: [WorkoutEquipment] {
        (equipment ?? []).compactMap { item in
            item.recentRank.map { (rank: $0, item: item) }
        }.sorted { $0.rank < $1.rank }.map(\.item)
    }

    var body: some View {
        if !recent.isEmpty {
            Section {
                ForEach(recent) { item in
                    Button {
                        selected = item
                    } label: {
                        selectionLabel(item.name, icon: "clock.arrow.circlepath", checked: selected?.id == item.id, item: item)
                    }
                }
            } header: {
                Label("Recently used for this exercise", systemImage: "clock")
            }
        }

        Section {
            Button {
                selected = nil
            } label: {
                selectionLabel("No equipment", icon: "figure.strengthtraining.traditional", checked: selected == nil)
            }
            if loading {
                ProgressView("Finding equipment")
            } else if let equipment, !equipment.isEmpty {
                NavigationLink {
                    WorkoutEquipmentList(model: model, equipment: equipment, selected: $selected)
                } label: {
                    LabeledContent("Browse equipment", value: selected?.name ?? "")
                }
                .accessibilityIdentifier("exercise-picker-equipment")
            } else if equipment == nil {
                Button("Retry equipment lookup", systemImage: "arrow.clockwise") {
                    Task { await retry() }
                }
            }
            if let selected {
                if equipment?.contains(where: { $0.id == selected.id }) != true {
                    LabeledContent("Selected equipment", value: selected.name)
                }
                NavigationLink {
                    EquipmentPhotosScreen(model: model, machineId: selected.id, machineName: selected.name, canEdit: true,
                                          onPhotosChanged: retry)
                } label: {
                    Label("Equipment photos", systemImage: "photo.on.rectangle")
                }
            }
        } header: {
            Text(exercise.name)
        } footer: {
            if case .replace(let replaced) = purpose, !replaced.sets.isEmpty {
                Text("The replacement keeps the logged sets and session notes.")
            }
            if case .changeEquipment(let entry, _) = purpose, !entry.sets.isEmpty {
                Text("Your logged sets stay with their original equipment.")
            }
        }
    }

    private func selectionLabel(_ title: String, icon: String, checked: Bool, item: WorkoutEquipment? = nil) -> some View {
        HStack {
            if let item, let photoId = item.previewPhotoId {
                EquipmentThumbnail(model: model, machineId: item.id, photoId: photoId)
                Text(title)
            } else {
                Label(title, systemImage: icon)
            }
            Spacer()
            if checked {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange).accessibilityHidden(true)
            }
        }
        .fontWeight(checked ? .semibold : .regular)
        .accessibilityAddTraits(checked ? .isSelected : [])
    }
}

private struct WorkoutEquipmentList: View {
    @ObservedObject var model: HaearnModel
    @Environment(\.dismiss) private var dismiss
    let equipment: [WorkoutEquipment]
    @Binding var selected: WorkoutEquipment?
    @State private var search = ""

    private var matches: [WorkoutEquipment] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? equipment : equipment.filter { $0.name.localizedStandardContains(query) }
    }

    var body: some View {
        List {
            if matches.isEmpty {
                ContentUnavailableView.search(text: search)
            }
            ForEach(matches) { item in
                Button {
                    selected = item
                    dismiss()
                } label: {
                    HStack {
                        if let photoId = item.previewPhotoId {
                            EquipmentThumbnail(model: model, machineId: item.id, photoId: photoId)
                        }
                        Text(item.name).foregroundStyle(.primary)
                        Spacer()
                        if item.id == selected?.id {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                    .accessibilityAddTraits(item.id == selected?.id ? .isSelected : [])
                }
            }
        }
        .navigationTitle("Workout equipment")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find equipment")
    }
}
