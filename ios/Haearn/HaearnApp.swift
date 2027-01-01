import SwiftUI
import UIKit

@main
struct HaearnApp: App {
    static let keepWorkoutScreenAwakeKey = "keepWorkoutScreenAwake"

    @UIApplicationDelegateAdaptor(NativePushDelegate.self) private var pushDelegate
    private let appSwitcherPrivacy = AppSwitcherPrivacy()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(HaearnApp.keepWorkoutScreenAwakeKey) private var keepWorkoutScreenAwake = false
    @StateObject private var model = HaearnModel()
    @State private var presentedError = ""
    @State private var showingError = false

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    switch model.screen {
                    case .opening:
                        VStack(spacing: 16) {
                            if model.busy {
                                ProgressView("Opening Haearn")
                            } else {
                                Button("Connect to Haearn") { Task { await model.restore() } }
                            }
                        }
                    case .signIn, .verification:
                        AuthenticationScreen(model: model)
                    case .signedIn(let profile):
                        SignedInScreen(model: model, profile: profile)
                    }
                }
                .accessibilityHidden(scenePhase != .active)
                if scenePhase != .active {
                    Color.black.ignoresSafeArea()
                        .accessibilityHidden(true)
                }
            }
            .tint(.orange)
            .preferredColorScheme(.dark)
            .task {
                model.listenForWatchSignIn()
                WorkoutCompanion.shared.activate()
                ExportFile.prepareForLaunch()
                pushDelegate.attach(model)
                await model.restore()
                await model.syncNativePushAuthorization()
            }
            .onReceive(NotificationCenter.default.publisher(for: WorkoutCompanion.refresh)) { _ in
                guard scenePhase == .active, case .signedIn = model.screen else { return }
                Task {
                    let open = model.workout?.id
                    let active = model.activeWorkoutID
                    await model.loadWorkouts()
                    if let open, model.workout?.id == open, open == active || open == model.activeWorkoutID {
                        await model.loadWorkout(open)
                    }
                }
            }
            .onOpenURL { model.handleWorkoutLink($0) }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase != .active { model.cancelWatchSignIn() }
                model.restTimer.setForeground(phase == .active)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await model.resumeWorkoutActivity(refreshWorkoutIndex: keepWorkoutScreenAwake) }
                }
            }
            .onChange(of: model.error) { _, message in
                if let message {
                    presentedError = message
                    showingError = true
                }
            }
            .alert(item: $model.watchApproval) { request in
                let owner = model.signedInAccountId
                let name = if case let .signedIn(profile) = model.screen { profile.name } else { "this account" }
                return Alert(title: Text("Sign in on Apple Watch?"),
                    message: Text("Allow your paired watch to access Haearn as \(name)? Approve only if you just requested this on your watch."),
                    primaryButton: .default(Text("Approve")) { Task { await model.approveWatchSignIn(request, owner: owner) } },
                    secondaryButton: .cancel(Text("Decline")) { request.respond() })
            }
            .alert("Haearn", isPresented: $showingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(presentedError)
            }
        }
        .onChange(of: keepWorkoutScreenAwake && scenePhase == .active && model.hasWorkoutInProgress, initial: true) { _, awake in
            UIApplication.shared.isIdleTimerDisabled = awake
        }
    }
}

@MainActor
final class AppSwitcherPrivacy: NSObject {
    private final class Cover: UIView {}

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneDidEnterBackground),
                           name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate),
                           name: UIScene.didActivateNotification, object: nil)
    }

    @objc private func sceneDidEnterBackground(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        Self.cover(scene.windows)
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        Self.uncover(scene.windows)
    }

    static func cover(_ windows: [UIWindow]) {
        for window in windows where !window.isHidden {
            let cover = window.subviews.compactMap { $0 as? Cover }.first ?? Cover(frame: window.bounds)
            cover.frame = window.bounds
            cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            cover.backgroundColor = .black
            cover.isOpaque = true
            cover.isUserInteractionEnabled = false
            cover.accessibilityViewIsModal = true
            window.addSubview(cover)
        }
    }

    static func uncover(_ windows: [UIWindow]) {
        for window in windows {
            for view in window.subviews where view is Cover {
                view.removeFromSuperview()
            }
        }
    }
}
