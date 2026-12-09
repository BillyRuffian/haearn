import SwiftUI

struct NotificationsScreen: View {
    @ObservedObject var model: HaearnModel
    @State private var selected: MobileNotification?

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.notificationFeed?.notifications ?? []) { notification in
                    Button {
                        if notification.workoutId != nil && notification.analysisId != nil {
                            selected = notification
                            return
                        }
                        Task {
                            let marked = notification.read ? true : await model.markNotificationRead(notification.id)
                            if marked {
                                selected = notification
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(notification.title).font(notification.read ? .body : .headline)
                            Text(notification.message).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .accessibilityHint(notification.read ? "Read" : "Unread")
                    }
                }
            }
            .overlay {
                if model.notificationFeed?.notifications.isEmpty == true {
                    ContentUnavailableView("No notifications", systemImage: "bell")
                }
            }
            .navigationTitle("Notifications")
            .toolbar {
                if (model.notificationFeed?.unreadCount ?? 0) > 0 {
                    Button("Mark all read") { Task { await model.markAllNotificationsRead() } }
                }
            }
            .disabled(model.busy)
            .refreshable { await model.loadNotifications() }
            .task { await model.loadNotifications() }
            .onChange(of: model.nativePushSelection?.id, initial: true) { _, id in
                if id != nil { selected = model.consumeNativePushSelection() }
            }
            .sheet(item: $selected) { notification in
                if let workout = notification.workoutId, let review = notification.analysisId {
                    NavigationStack {
                        WorkoutCoachingScreen(model: model, workoutId: workout, initialReviewId: review)
                    }
                } else {
                    NotificationDetails(notification: notification)
                }
            }
        }
    }
}

private struct NotificationDetails: View {
    @Environment(\.dismiss) private var dismiss
    let notification: MobileNotification

    var body: some View {
        NavigationStack {
            Form {
                Text(notification.message)
                Text(notification.createdAt, format: .dateTime.day().month().year().hour().minute())
                    .foregroundStyle(.secondary)
            }
            .navigationTitle(notification.title)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
