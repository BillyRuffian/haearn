import SwiftUI

@main
struct HaearnApp: App {
    @UIApplicationDelegateAdaptor(NativePushDelegate.self) private var pushDelegate
    @Environment(\.scenePhase) private var scenePhase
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
                pushDelegate.attach(model)
                await model.restore()
                await model.syncNativePushAuthorization()
            }
            .onOpenURL { model.handleWorkoutLink($0) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await model.resumeWorkoutActivity() } }
            }
            .onChange(of: model.error) { _, message in
                if let message {
                    presentedError = message
                    showingError = true
                }
            }
            .alert("Haearn", isPresented: $showingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(presentedError)
            }
        }
    }
}
