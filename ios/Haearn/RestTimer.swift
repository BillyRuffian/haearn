import AVFoundation
import SwiftUI
import UIKit
import UserNotifications

@MainActor
final class RestTimer: ObservableObject {
    static let fallbackDuration = 90
    static let defaultRange = 30...300
    nonisolated static let finalSeconds = 4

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

    enum Cue: String, Sendable {
        case tick = "RestTick"
        case complete = "RestComplete"

        var soundFile: String { rawValue + ".wav" }
    }

    @Published private(set) var countdown: Countdown? {
        didSet {
            guard oldValue != countdown else { return }
            scheduleForegroundCues()
            onChange?()
        }
    }
    @Published var isExpanded = false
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
    private var foreground = false
    private var cueTask: Task<Void, Never>?
    private let soundPlayer = RestTimerSoundPlayer()

    func setForeground(_ active: Bool) {
        guard active != foreground else { return }
        foreground = active
        scheduleForegroundCues()
        if !active { Task { await soundPlayer.stop() } }
    }

    static func cueSchedule(deadline: Date, after now: Date) -> [(date: Date, cue: Cue)] {
        (0...finalSeconds).reversed().compactMap { remaining in
            let date = deadline.addingTimeInterval(-Double(remaining))
            return date > now ? (date, remaining == 0 ? .complete : .tick) : nil
        }
    }

    private func scheduleForegroundCues() {
        cueTask?.cancel()
        guard foreground, let deadline else { return }
        let events = Self.cueSchedule(deadline: deadline, after: .now)
        cueTask = Task { [weak self] in
            for (date, cue) in events {
                try? await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                guard !Task.isCancelled, UIApplication.shared.applicationState == .active else { return }
                if Date().timeIntervalSince(date) < 0.7 { self?.play(cue) }
            }
        }
    }

    private func play(_ cue: Cue) {
        if cue == .complete {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            AccessibilityNotification.Announcement("Rest complete").post()
        } else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.75)
        }

        Task { await soundPlayer.play(cue) }
    }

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
        if updated == now && foreground && UIApplication.shared.applicationState == .active {
            play(.complete)
        }
    }

    func clear() {
        countdown = nil
        isExpanded = false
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
        content.sound = UNNotificationSound(named: UNNotificationSoundName(Cue.complete.soundFile))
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

private actor RestTimerSoundPlayer {
    private var players: [RestTimer.Cue: AVAudioPlayer] = [:]

    func play(_ cue: RestTimer.Cue) {
        if players.isEmpty {
            // Mix with workout music and honour the device's Silent mode.
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        }
        if players[cue] == nil, let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "wav") {
            players[cue] = try? AVAudioPlayer(contentsOf: url)
        }
        players[cue]?.currentTime = 0
        players[cue]?.play()
    }

    func stop() {
        for player in players.values { player.stop() }
    }
}

struct RestTimerDock: View {
    @ObservedObject var model: HaearnModel
    @ObservedObject var timer: RestTimer

    @State private var editingDefault = false
    @State private var draftSeconds = RestTimer.fallbackDuration
    @GestureState private var handleDrag: CGFloat = 0
    @ScaledMetric(relativeTo: .largeTitle) private var expandedDigitSize = 92.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private let ember = Color(red: 1, green: 0.48, blue: 0.22)
    private let hot = Color(red: 1, green: 0.68, blue: 0.32)

    init(model: HaearnModel) {
        self.model = model
        self.timer = model.restTimer
    }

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
        .sheet(isPresented: $editingDefault) { defaultEditor }
    }

    private var idle: some View {
        HStack(spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                timer.start(seconds: model.defaultRestSeconds)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "timer").font(.title3.weight(.semibold))
                        .foregroundStyle(ember)
                    Text("Start rest timer").font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "play.fill").font(.caption.weight(.bold))
                        .foregroundStyle(ember)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Start rest timer")
            .accessibilityValue("\(model.defaultRestSeconds) seconds")
            Divider().frame(height: 24)
            Button {
                editingDefault = true
            } label: {
                Label(clock(model.defaultRestSeconds), systemImage: "slider.horizontal.3")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Default rest duration")
            .accessibilityValue("\(model.defaultRestSeconds) seconds")
        }
        .buttonStyle(WorkoutSpringButtonStyle())
        .modifier(TimerGlass(color: ember, intensity: 0.10, interactive: !reduceMotion))
    }

    private var defaultEditor: some View {
        NavigationStack {
            Form {
                Stepper("Rest duration: \(clock(draftSeconds))", value: $draftSeconds,
                    in: RestTimer.defaultRange, step: 15)
                    .accessibilityIdentifier("rest-default-stepper")
            }
            .navigationTitle("Default rest duration")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { draftSeconds = model.defaultRestSeconds }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingDefault = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.setRestDefault(draftSeconds)
                        editingDefault = false
                    }
                }
            }
        }
    }

    private func running(_ countdown: RestTimer.Countdown, at date: Date) -> some View {
        let seconds = countdown.remaining(at: date)
        let phase = Phase(seconds: seconds)
        let accent = phase == .resting ? ember : hot
        let fraction = phase == .complete ? 1 : countdown.fractionRemaining(at: date)
        let expanded = timer.isExpanded
        let compactHeight = verticalSizeClass == .compact
        let expandedLayout = compactHeight
            ? AnyLayout(HStackLayout(spacing: 16))
            : AnyLayout(VStackLayout(spacing: 8))
        return VStack(spacing: expanded ? 10 : 6) {
            expansionHandle
            if expanded {
                expandedLayout {
                    expandedReadout(seconds, phase: phase, accent: accent, compactHeight: compactHeight)
                    actions(phase: phase, accent: accent, expanded: true)
                }
                .frame(maxWidth: .infinity)
            } else if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    readout(seconds, fraction: fraction, phase: phase, accent: accent)
                    actions(phase: phase, accent: accent)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 10) {
                    readout(seconds, fraction: fraction, phase: phase, accent: accent)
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
        .padding(.bottom, 10)
        .modifier(TimerGlass(color: accent, intensity: phase.glow))
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.75), value: phase)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.85), value: expanded)
    }

    private var expansionHandle: some View {
        Button {
            setExpanded(!timer.isExpanded)
        } label: {
            Capsule()
                .fill(.secondary)
                .frame(width: 36, height: 5)
                .offset(y: reduceMotion ? 0 : min(6, max(-6, handleDrag / 5)))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(timer.isExpanded ? "Collapse rest timer" : "Expand rest timer")
        .accessibilityIdentifier("rest-timer-size")
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .global)
                .updating($handleDrag) { value, position, _ in position = value.translation.height }
                .onEnded { value in
                    let drag = value.translation
                    guard abs(drag.height) >= 28, abs(drag.height) > abs(drag.width) else { return }
                    setExpanded(drag.height < 0)
                }
        )
    }

    private func setExpanded(_ expanded: Bool) {
        guard expanded != timer.isExpanded else { return }
        timer.isExpanded = expanded
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private func expandedReadout(_ seconds: Int, phase: Phase, accent: Color, compactHeight: Bool) -> some View {
        VStack(spacing: 2) {
            Text(phase == .complete ? "Rest complete" : phase == .finalSeconds ? "Final seconds" : "Rest timer")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(phase == .resting ? Color.secondary : accent)
            countdownText(seconds, font: .system(size: min(expandedDigitSize, compactHeight ? 58 : 112),
                                                 weight: .bold, design: .monospaced))
                .accessibilityHidden(phase == .complete)
        }
    }

    private func readout(_ seconds: Int, fraction: Double, phase: Phase, accent: Color) -> some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(accent.opacity(phase == .complete ? 0.24 : 0.11))
                Circle().strokeBorder(accent.opacity(0.20), lineWidth: 2)
                Circle().inset(by: 1)
                    .trim(from: 0, to: fraction)
                    .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion || scenePhase != .active ? nil : .linear(duration: 0.2), value: fraction)
                Image(systemName: phase == .complete ? "checkmark" : "timer")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(accent)
                    .symbolEffect(.bounce, value: !reduceMotion && phase != .resting ? seconds + 1 : 0)
            }
            .frame(width: 38, height: 38)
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
                    countdownText(seconds, font: .system(.largeTitle, design: .monospaced, weight: .bold))
                }
            }
        }
        .layoutPriority(1)
    }

    private func countdownText(_ seconds: Int, font: Font) -> some View {
        let animated = !reduceMotion && scenePhase == .active
        let finalTick = (1...RestTimer.finalSeconds).contains(seconds)
        return Text(clock(seconds))
            .font(font)
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .foregroundStyle(finalTick || seconds == 0 ? hot : Color.primary)
            .contentTransition(animated ? .numericText(countsDown: true) : .identity)
            .animation(animated ? .easeOut(duration: finalTick ? 0.32 : 0.20) : nil, value: seconds)
            .keyframeAnimator(initialValue: 1.0, trigger: animated && finalTick ? seconds : 0) { content, scale in
                content
                    .scaleEffect(animated && finalTick ? scale : 1)
                    .shadow(color: hot.opacity(animated && finalTick ? max(0, (scale - 1) * 3) : 0), radius: 10)
            } keyframes: { _ in
                CubicKeyframe(1.18, duration: 0.12)
                CubicKeyframe(1.0, duration: 0.42)
            }
            .accessibilityLabel("\(seconds) seconds remaining")
            .accessibilityIdentifier("rest-countdown")
    }

    private func actions(phase: Phase, accent: Color, expanded: Bool = false) -> some View {
        HStack(spacing: expanded ? 10 : 4) {
            if phase == .complete {
                Button("Dismiss") { timer.clear() }
                    .font((expanded ? Font.headline : .subheadline).weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, expanded ? 18 : 7)
                    .frame(minHeight: expanded ? 56 : 44)
                    .background(accent.opacity(expanded ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(Rectangle())
                    .buttonStyle(WorkoutSpringButtonStyle())
            } else {
                timerButton("Subtract 15 seconds", icon: "gobackward.15", tint: .white, expanded: expanded) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.adjustRestTimer(by: -15)
                }
                timerButton("Add 15 seconds", icon: "goforward.15", tint: .white, expanded: expanded) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    model.adjustRestTimer(by: 15)
                }
                timerButton("Skip", icon: "forward.end.fill", tint: accent, expanded: expanded) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    timer.clear()
                }
            }
        }
    }

    private func timerButton(_ label: String, icon: String, tint: Color, expanded: Bool,
                             action: @escaping () -> Void) -> some View {
        let size: CGFloat = expanded ? 56 : 44
        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: expanded ? 24 : 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size - 7, height: size - 7)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: expanded ? 14 : 12))
                .frame(width: size, height: size)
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
            else if seconds <= RestTimer.finalSeconds { self = .finalSeconds }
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
