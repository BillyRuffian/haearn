import ActivityKit
import SwiftUI
import WidgetKit

@main
struct WorkoutActivityWidget: Widget {
    private let workoutSymbol = "dumbbell.fill"
    private let accent = Color(red: 1, green: 0.66, blue: 0.35)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: workoutSymbol)
                    .font(.title2)
                    .foregroundStyle(accent)
                    .frame(width: 48, height: 48)
                    .background(accent.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(isResting(context) ? "Rest timer" : "Workout in progress")
                        .font(.headline)
                    setSummary(context.state)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 3) {
                    clock(context)
                        .font(.title2.bold().monospacedDigit())
                    if isResting(context) {
                        Text(context.attributes.startedAt, style: .timer)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .accessibilityHint("Workout elapsed time")
                    }
                }
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 95, alignment: .trailing)
            }
            .padding(16)
            .foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.14, green: 0.105, blue: 0.09))
            .widgetURL(WorkoutActivityAttributes.workoutURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(isResting(context) ? "Rest" : "Workout",
                          systemImage: workoutSymbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    clock(context)
                        .font(.title3.bold().monospacedDigit())
                        .frame(maxWidth: 82, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        setSummary(context.state)
                        Spacer()
                        if isResting(context) {
                            Text(context.attributes.startedAt, style: .timer)
                                .monospacedDigit()
                                .frame(maxWidth: 76)
                                .accessibilityHint("Workout elapsed time")
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: workoutSymbol)
                    .foregroundStyle(accent)
                    .accessibilityLabel(isResting(context) ? "Rest" : "Workout")
            } compactTrailing: {
                clock(context)
                    .font(.caption.bold().monospacedDigit())
                    .frame(maxWidth: 55, alignment: .trailing)
            } minimal: {
                Image(systemName: workoutSymbol)
                    .foregroundStyle(accent)
            }
            .widgetURL(WorkoutActivityAttributes.workoutURL)
            .keylineTint(accent)
        }
    }

    private func isResting(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> Bool {
        !context.isStale && context.state.restInterval != nil
    }

    @ViewBuilder
    private func clock(_ context: ActivityViewContext<WorkoutActivityAttributes>) -> some View {
        if isResting(context), let range = context.state.restInterval {
            Text(timerInterval: range, countsDown: true)
                .foregroundStyle(accent)
                .accessibilityHint("Rest time remaining")
        } else {
            Text(context.attributes.startedAt, style: .timer)
                .accessibilityHint("Workout elapsed time")
        }
    }

    private func setSummary(_ state: WorkoutActivityAttributes.ContentState) -> some View {
        let title = "\(state.workingSets) working \(state.workingSets == 1 ? "set" : "sets")"
        return Text(state.queuedSets == 0 ? title : "\(title) · \(state.queuedSets) queued")
    }
}
