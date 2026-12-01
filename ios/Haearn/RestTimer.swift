import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class RestTimer: ObservableObject {
    struct Countdown: Codable, Equatable {
        let startedAt: Date
        let deadline: Date

        func remaining(at date: Date) -> Int {
            Int(max(0, ceil(deadline.timeIntervalSince(date))))
        }

        func fractionRemaining(at date: Date) -> Double {
            let total = max(1, deadline.timeIntervalSince(startedAt))
            return min(1, max(0, deadline.timeIntervalSince(date) / total))
        }
    }

    @Published private(set) var countdown: Countdown? {
        didSet { if oldValue != countdown { onChange?() } }
    }
    var onChange: (() -> Void)?
    var deadline: Date? { countdown?.deadline }
    @Published private(set) var alertsEnabled = false
    var accountAllowsAlerts = false
    private struct SavedCountdown: Codable, Equatable {
        let accountID: Int
        let workoutID: Int
        let countdown: Countdown
    }

    private static let countdownKey = "workoutRestCountdown"
    private var savedCountdown = UserDefaults.standard.data(forKey: countdownKey)
        .flatMap { try? JSONDecoder().decode(SavedCountdown.self, from: $0) }
    private static let notificationKey = "restTimerNotificationID"
    private var notificationId = UserDefaults.standard.string(forKey: notificationKey) {
        didSet { UserDefaults.standard.set(notificationId, forKey: Self.notificationKey) }
    }
    private let center = UNUserNotificationCenter.current()

    func enableAlerts() async throws {
        alertsEnabled = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        if let deadline { schedule(at: deadline) }
    }

    func refreshAuthorization() async {
        let settings = await center.notificationSettings()
        alertsEnabled = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
    }

    func start(seconds: Int, now: Date = .now) {
        let date = now.addingTimeInterval(TimeInterval(max(1, seconds)))
        countdown = Countdown(startedAt: now, deadline: date)
        schedule(at: date)
    }

    func restore(accountID: Int, workoutID: Int, fallback: Countdown?) {
        let persisted = savedCountdown.flatMap { saved in
            saved.accountID == accountID && saved.workoutID == workoutID ? saved.countdown : nil
        }
        guard countdown == nil, let active = persisted ?? fallback, active.deadline > .now else { return }
        countdown = active
    }

    func remember(accountID: Int, workoutID: Int) {
        let next = countdown.flatMap { value in
            value.deadline > .now ? SavedCountdown(accountID: accountID, workoutID: workoutID, countdown: value) : nil
        }
        guard savedCountdown != next else { return }
        savedCountdown = next
        UserDefaults.standard.set(next.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.countdownKey)
    }

    func forgetSavedCountdown() {
        savedCountdown = nil
        UserDefaults.standard.removeObject(forKey: Self.countdownKey)
    }

    func adjust(seconds: Int, now: Date = .now) {
        guard let countdown, countdown.deadline > now else { return }
        let updated = max(now, countdown.deadline.addingTimeInterval(TimeInterval(seconds)))
        self.countdown = Countdown(startedAt: countdown.startedAt, deadline: updated)
        schedule(at: updated)
    }

    func clear() {
        countdown = nil
        cancelScheduled()
    }

    func remaining(at date: Date) -> Int {
        countdown?.remaining(at: date) ?? 0
    }

    private func schedule(at deadline: Date) {
        cancelScheduled()
        guard alertsEnabled, accountAllowsAlerts, deadline > .now else { return }
        let id = "haearn-rest-\(UUID().uuidString)"
        notificationId = id
        let content = UNMutableNotificationContent()
        content.title = "Rest complete"
        content.body = "Your rest timer has ended."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        Task {
            do {
                try await center.add(request)
            } catch {
                if notificationId == id { notificationId = nil }
                return
            }
            if notificationId != id { center.removePendingNotificationRequests(withIdentifiers: [id]) }
        }
    }

    private func cancelScheduled() {
        guard let notificationId else { return }
        center.removePendingNotificationRequests(withIdentifiers: [notificationId])
        center.removeDeliveredNotifications(withIdentifiers: [notificationId])
        self.notificationId = nil
    }
}

struct RestTimerDock: View {
    @ObservedObject var timer: RestTimer
    let defaultSeconds: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    private let ember = Color(red: 1, green: 0.48, blue: 0.22)
    private let hot = Color(red: 1, green: 0.68, blue: 0.32)

    var body: some View {
        Group {
            if let countdown = timer.countdown {
                TimelineView(.periodic(from: .now, by: 0.2)) { context in
                    running(countdown, at: context.date)
                }
                .transition(reduceMotion ? .identity : .offset(y: 12).combined(with: .opacity))
            } else {
                idle
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.77), value: timer.countdown != nil)
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: 520)
    }

    private var idle: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            timer.start(seconds: defaultSeconds)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "timer").font(.title3.weight(.semibold))
                    .foregroundStyle(ember)
                Text("Start rest timer").font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(clock(defaultSeconds)).font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                Image(systemName: "play.fill").font(.caption.weight(.bold))
                    .foregroundStyle(ember)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkoutSpringButtonStyle())
        .accessibilityLabel("Start rest timer")
        .accessibilityValue("\(defaultSeconds) seconds")
        .modifier(TimerGlass(color: ember, intensity: 0.10, interactive: !reduceMotion))
    }

    private func running(_ countdown: RestTimer.Countdown, at date: Date) -> some View {
        let seconds = countdown.remaining(at: date)
        let phase = Phase(seconds: seconds)
        let accent = phase == .resting ? ember : hot
        return VStack(spacing: 9) {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    readout(seconds, phase: phase, accent: accent)
                    actions(phase: phase, accent: accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    readout(seconds, phase: phase, accent: accent)
                    Spacer(minLength: 0)
                    actions(phase: phase, accent: accent)
                }
            }
            if reduceMotion || scenePhase != .active || phase == .complete {
                progressTrack(countdown, at: date, phase: phase, accent: accent)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { frame in
                    progressTrack(countdown, at: frame.date, phase: phase, accent: accent)
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .modifier(TimerGlass(color: accent, intensity: phase.glow))
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.75), value: phase)
        .onChange(of: seconds) { previous, current in
            guard scenePhase == .active, previous > current else { return }
            if current == 0 && previous <= 2 {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                AccessibilityNotification.Announcement("Rest complete").post()
            } else if (1...4).contains(current) && previous == current + 1 {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.75)
            }
        }
    }

    private func readout(_ seconds: Int, phase: Phase, accent: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: phase == .complete ? "checkmark" : "timer")
                .font(.body.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 34, height: 34)
                .background(accent.opacity(0.13), in: Circle())
                .overlay { Circle().strokeBorder(accent.opacity(0.32), lineWidth: 1) }
                .symbolEffect(.bounce, value: !reduceMotion && phase != .resting ? seconds + 1 : 0)
                .accessibilityHidden(true)
            if phase == .complete {
                Text("Rest complete")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(accent)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(phase == .finalSeconds ? "Final seconds" : "Rest timer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(phase == .finalSeconds ? accent : .secondary)
                        .accessibilityHidden(true)
                    Text(clock(seconds))
                        .font(.system(.largeTitle, design: .monospaced, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .contentTransition(reduceMotion ? .identity : .numericText(countsDown: true))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: seconds)
                        .accessibilityLabel("\(seconds) seconds remaining")
                        .accessibilityIdentifier("rest-countdown")
                }
            }
        }
        .layoutPriority(1)
    }

    private func actions(phase: Phase, accent: Color) -> some View {
        HStack(spacing: 4) {
            if phase == .complete {
                Button("Dismiss") { timer.clear() }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .buttonStyle(WorkoutSpringButtonStyle())
            } else {
                timerButton("Subtract 15 seconds", icon: "gobackward.15", tint: .white) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    timer.adjust(seconds: -15)
                }
                timerButton("Add 15 seconds", icon: "goforward.15", tint: .white) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    timer.adjust(seconds: 15)
                }
                timerButton("Skip", icon: "forward.end.fill", tint: accent) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    timer.clear()
                }
            }
        }
    }

    private func timerButton(_ label: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 37, height: 37)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkoutSpringButtonStyle())
        .accessibilityLabel(label)
    }

    private func progressTrack(_ countdown: RestTimer.Countdown, at date: Date, phase: Phase, accent: Color) -> some View {
        GeometryReader { geometry in
            let fraction = phase == .complete ? 1 : countdown.fractionRemaining(at: date)
            let width = geometry.size.width * fraction
            let sweep = date.timeIntervalSince(countdown.startedAt).truncatingRemainder(dividingBy: 2.8) / 2.8
            Capsule().fill(.white.opacity(0.13))
                .overlay(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: [ember, accent], startPoint: .leading, endPoint: .trailing))
                        .overlay {
                            if !reduceMotion && scenePhase == .active && phase != .complete {
                                LinearGradient(colors: [.clear, .white.opacity(0.47), .clear],
                                               startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 44)
                                    .position(x: (width + 44) * sweep - 22, y: 2.5)
                            }
                        }
                        .frame(width: width)
                        .clipShape(Capsule())
                }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }

    private func clock(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    private enum Phase: Equatable {
        case resting, finalSeconds, complete

        init(seconds: Int) {
            if seconds == 0 { self = .complete }
            else if seconds <= 4 { self = .finalSeconds }
            else { self = .resting }
        }

        var glow: Double {
            switch self {
            case .resting: 0.14
            case .finalSeconds: 0.25
            case .complete: 0.32
            }
        }
    }
}

private struct TimerGlass: ViewModifier {
    let color: Color
    let intensity: Double
    var interactive = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 21)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(color.opacity(intensity)).interactive(interactive), in: shape)
        } else {
            content
                .background {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(color.opacity(intensity)) }
                        .overlay { shape.strokeBorder(color.opacity(intensity + 0.16)) }
                }
        }
    }
}

struct WorkoutSpringButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.77 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.52),
                       value: configuration.isPressed)
    }
}
