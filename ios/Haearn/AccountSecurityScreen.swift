import SwiftUI

struct MobileAccountCapabilities: Decodable {
    let registrationEnabled: Bool
}

struct MobileDeviceSession: Decodable, Identifiable {
    let id: Int
    let current: Bool
    let createdAt: Date
    let expiresAt: Date
}

enum MobileAccountAction: String, Identifiable {
    case registration, recovery, email, password

    var id: Self { self }

    var title: String {
        switch self {
        case .registration: "Create account"
        case .recovery: "Reset password"
        case .email: "Change email"
        case .password: "Change password"
        }
    }
}

struct AccountSecurityScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var action: MobileAccountAction?
    @State private var devices: [MobileDeviceSession]?
    @State private var toRevoke: MobileDeviceSession?

    var body: some View {
        List {
            Section("Account") {
                Button("Change email") { action = .email }
                Button("Change password") { action = .password }
            }
            Section("Signed-in iOS devices") {
                if let devices {
                    ForEach(devices) { device in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(device.current ? "This installation" : "iOS installation").font(.headline)
                            Text("Signed in \(device.createdAt.formatted(date: .abbreviated, time: .shortened))")
                            Text("Expires \(device.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                            if !device.current {
                                Button("Revoke access", role: .destructive) { toRevoke = device }
                                    .buttonStyle(.borderless)
                            }
                        }
                        .font(.subheadline)
                    }
                } else if model.busy {
                    ProgressView()
                } else {
                    Button("Load devices") { Task { await load() } }
                }
            }
        }
        .navigationTitle("Account security")
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $action) { item in MobileAccountForm(model: model, action: item) }
        .alert("Revoke access?", isPresented: Binding(get: { toRevoke != nil }, set: { if !$0 { toRevoke = nil } }),
               presenting: toRevoke) { device in
            Button("Cancel", role: .cancel) {}
            Button("Revoke access", role: .destructive) {
                Task {
                    if await model.performPlanning({ try await $0.revokeDevice(device.id); return true }) == true {
                        await load()
                    }
                }
            }
        }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.devices() }) { devices = result }
    }
}

struct MobileAccountForm: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let action: MobileAccountAction
    @State private var email = ""
    @State private var name = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var current = ""
    @State private var code = ""
    @State private var challenge: String?
    @State private var completed = false

    var body: some View {
        NavigationStack {
            Form {
                if completed {
                    Text(action == .registration ? "Account created. Sign in with your new account." : "Password reset. Sign in with your new password.")
                    Button("Return to sign in") { dismiss() }
                } else {
                    input
                    if challenge != nil {
                        Text("Enter the verification code sent to the email address you entered.").foregroundStyle(.secondary)
                        TextField("Verification code", text: $code)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                            .accessibilityIdentifier("account-code")
                    }
                }
            }
            .navigationTitle(action.title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if !completed {
                    ToolbarItem(placement: .confirmationAction) {
                        if action == .password || challenge != nil {
                            Button("Save") { Task { await submit() } }.disabled(!canSubmit || model.busy)
                        } else {
                            Button("Send code") { Task { await requestCode() } }
                                .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.busy ||
                                          (action == .email && current.isEmpty))
                        }
                    }
                }
            }
            .interactiveDismissDisabled(model.busy)
        }
    }

    @ViewBuilder
    private var input: some View {
        if action != .password {
            TextField(action == .email ? "New email" : "Email", text: $email)
                .textContentType(.emailAddress).textInputAutocapitalization(.never).keyboardType(.emailAddress)
                .disabled(challenge != nil)
                .accessibilityIdentifier("account-email")
        }
        if action == .registration && challenge != nil { TextField("Name", text: $name).textContentType(.name) }
        if action == .email || action == .password {
            SecureField("Current password", text: $current).textContentType(.password)
        }
        if action == .password || (challenge != nil && action != .email) {
            SecureField("New password", text: $password).textContentType(.newPassword)
            SecureField("Confirm password", text: $confirmation).textContentType(.newPassword)
            Text("Use at least eight characters.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var canSubmit: Bool {
        let passwordReady = password == confirmation && password.count >= 8 && password.utf8.count <= 72
        switch action {
        case .registration: return !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && passwordReady && code.count == 8
        case .recovery: return passwordReady && code.count == 8
        case .email: return !current.isEmpty && code.count == 8
        case .password: return !current.isEmpty && passwordReady
        }
    }

    private func requestCode() async {
        if let result = await model.performPlanning({ try await $0.requestAccountCode(action, email: email, currentPassword: current) }) {
            challenge = result
        }
    }

    private func submit() async {
        let ok = await model.performPlanning { api in
            try await api.submitAccountChange(action, challenge: challenge, code: code, name: name, password: password, currentPassword: current)
            return true
        }
        guard ok == true else { return }
        if action == .password || action == .email {
            dismiss()
            await model.endLocalSessionAfterAccountChange()
        } else {
            completed = true
        }
    }
}

struct AccountExport: Decodable {
    let filename: String
    let content: String
}

struct DataExportScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var file: ExportFile?

    var body: some View {
        Form {
            Button("All workout data (JSON)") { Task { await prepare("json") } }
            Button("Workout history (CSV)") { Task { await prepare("workouts") } }
            Button("Personal records (CSV)") { Task { await prepare("records") } }
        }
        .navigationTitle("Export data")
        .disabled(model.busy)
        .sheet(item: $file, onDismiss: { file = nil }) { item in
            DataExportShare(file: item)
        }
    }

    private func prepare(_ kind: String) async {
        file = await model.performPlanning { api in
            try ExportFile(export: await api.accountExport(kind))
        }
    }
}

final class ExportFile: Identifiable {
    private static let directoryName = "HaearnAccountExports"
    private static let launchCleanup: Void = discardInterruptedExports(in: FileManager.default.temporaryDirectory)
    let id = UUID()
    let url: URL

    static func prepareForLaunch() {
        _ = launchCleanup
    }

    init(export: AccountExport, temporaryDirectory: URL? = nil) throws {
        let name = URL(filePath: export.filename).lastPathComponent
        guard !name.isEmpty, name == export.filename, name != ".", name != ".." else { throw APIError.invalidResponse }
        if temporaryDirectory == nil { Self.prepareForLaunch() }
        let base = temporaryDirectory ?? FileManager.default.temporaryDirectory
        let folder = base.appending(path: Self.directoryName, directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
        url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do { try Data(export.content.utf8).write(to: url, options: [.atomic, .completeFileProtection]) }
        catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func discard() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    deinit { discard() }

    static func discardInterruptedExports(in directory: URL) {
        let files = FileManager.default
        try? files.removeItem(at: directory.appending(path: directoryName, directoryHint: .isDirectory))

        // Older versions staged just one server-named export per UUID directory.
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        for folder in children where UUID(uuidString: folder.lastPathComponent) != nil {
            guard let info = try? folder.resourceValues(forKeys: keys),
                  info.isDirectory == true, info.isSymbolicLink == false,
                  let contents = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey]),
                  contents.count == 1, let export = contents.first,
                  (try? export.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let pattern = #"^haearn-(?:\d{4}-\d{2}-\d{2}\.json|(?:workouts|records)-\d{4}-\d{2}-\d{2}\.csv)$"#
            if export.lastPathComponent.range(of: pattern, options: .regularExpression) != nil {
                try? files.removeItem(at: folder)
            }
        }
    }
}

private struct DataExportShare: UIViewControllerRepresentable {
    let file: ExportFile

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let activity = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        activity.completionWithItemsHandler = { [file] _, _, _, _ in file.discard() }
        return activity
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
