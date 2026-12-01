import SwiftUI

struct AdministrationOverview: Decodable {
    let registrationsEnabled: Bool
    let users: Int
    let workouts: Int
    let sets: Int
    let globalExercises: Int
}

struct AdminAccount: Decodable, Identifiable {
    let id: Int
    let name: String
    let emailAddress: String
    let admin: Bool
    let active: Bool
}

struct AdminAuditEntry: Decodable, Identifiable {
    let id: Int
    let action: String
    let actor: String
    let target: String?
    let createdAt: Date
}

struct AdministrationScreen: View {
    @ObservedObject var model: HaearnModel
    let adminID: Int
    @State private var overview: AdministrationOverview?
    @State private var changingRegistration = false

    var body: some View {
        List {
            if let overview {
                Section("Overview") {
                    LabeledContent("Users", value: overview.users.formatted())
                    LabeledContent("Workouts", value: overview.workouts.formatted())
                    LabeledContent("Sets", value: overview.sets.formatted())
                    LabeledContent("Global exercises", value: overview.globalExercises.formatted())
                }
                Section("Registration") {
                    LabeledContent("New accounts", value: overview.registrationsEnabled ? "Open" : "Closed")
                    Button(overview.registrationsEnabled ? "Close registration" : "Open registration") {
                        changingRegistration = true
                    }
                }
            } else if model.busy {
                ProgressView()
            } else {
                Button("Load overview") { Task { await load() } }
            }
            Section {
                NavigationLink("Find accounts") { AdminSearchScreen(model: model, adminID: adminID) }
                NavigationLink("Audit log") { AdminAuditScreen(model: model) }
            }
        }
        .navigationTitle("Administration")
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $changingRegistration) {
            if let overview {
                let desired = !overview.registrationsEnabled
                AdminReauthentication(model: model, title: desired ? "Open registration" : "Close registration") { password in
                    if let updated = await model.performPlanning({
                        try await $0.setRegistration(enabled: desired, password: password)
                    }) {
                        self.overview = updated
                        return true
                    }
                    return false
                }
            }
        }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.administration() }) { overview = result }
    }
}

private struct AdminSearchScreen: View {
    @ObservedObject var model: HaearnModel
    let adminID: Int
    @State private var search = ""
    @State private var accounts: [AdminAccount] = []

    var body: some View {
        List {
            TextField("Name or email address", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await load() } }
            Button("Search") { Task { await load() } }
                .disabled(search.trimmingCharacters(in: .whitespaces).count < 2 || model.busy)
            ForEach(accounts) { account in
                NavigationLink {
                    AdminAccountScreen(model: model, account: account, isCurrent: account.id == adminID)
                } label: {
                    VStack(alignment: .leading) {
                        Text(account.name)
                        Text(account.emailAddress).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Find accounts")
        .refreshable { await load() }
    }

    private func load() async {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { return }
        if let result = await model.performPlanning({ try await $0.adminAccounts(query) }) { accounts = result }
    }
}

private struct AdminAccountScreen: View {
    enum Change: String, Identifiable {
        case deactivate, reactivate, grant, remove

        var id: Self { self }
        var title: String {
            switch self {
            case .deactivate: "Deactivate account"
            case .reactivate: "Reactivate account"
            case .grant: "Grant administrator access"
            case .remove: "Remove administrator access"
            }
        }
        var operation: String { self == .grant || self == .remove ? "change_role" : rawValue }
        var admin: Bool? {
            switch self {
            case .grant: true
            case .remove: false
            default: nil
            }
        }
    }

    @ObservedObject var model: HaearnModel
    @State var account: AdminAccount
    let isCurrent: Bool
    @State private var change: Change?

    var body: some View {
        List {
            LabeledContent("Email", value: account.emailAddress)
            LabeledContent("Status", value: account.active ? "Active" : "Deactivated")
            LabeledContent("Role", value: account.admin ? "Administrator" : "Member")
            if !isCurrent {
                let status: Change = account.active ? .deactivate : .reactivate
                let role: Change = account.admin ? .remove : .grant
                Section {
                    Button(status.title, role: account.active ? .destructive : nil) { change = status }
                    Button(role.title, role: account.admin ? .destructive : nil) { change = role }
                }
            }
        }
        .navigationTitle(account.name)
        .sheet(item: $change) { action in
            AdminReauthentication(model: model, title: action.title) { password in
                if let updated = await model.performPlanning({
                    try await $0.changeAdminAccount(account.id, operation: action.operation, admin: action.admin, password: password)
                }) {
                    account = updated
                    return true
                }
                return false
            }
        }
    }
}

private struct AdminAuditScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var entries: [AdminAuditEntry]?

    var body: some View {
        List {
            if let entries {
                if entries.isEmpty { Text("No audit entries") }
                ForEach(entries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.action.replacingOccurrences(of: "_", with: " ").capitalized)
                        Text(entry.actor + (entry.target.map { " → " + $0 } ?? "")).foregroundStyle(.secondary)
                        Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if model.busy {
                ProgressView()
            } else {
                Button("Load audit log") { Task { await load() } }
            }
        }
        .navigationTitle("Audit log")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        if let result = await model.performPlanning({ try await $0.adminAudit() }) { entries = result }
    }
}

private struct AdminReauthentication: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: HaearnModel
    let title: String
    let submit: (String) async -> Bool
    @State private var password = ""

    var body: some View {
        NavigationStack {
            Form {
                SecureField("Current password", text: $password).textContentType(.password)
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm") {
                        let currentPassword = password
                        password = ""
                        Task { if await submit(currentPassword) { dismiss() } }
                    }
                    .disabled(password.isEmpty || model.busy)
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
    }
}
