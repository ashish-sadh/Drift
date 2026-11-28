import ActivityKit
import SwiftUI
import WidgetKit

/// Lock screen + Dynamic Island for an in-progress workout: the workout clock
/// and, between sets, the rest countdown. Timers are rendered by the system
/// (`Text(_:style:)` / `Text(timerInterval:)`), so they tick with the app
/// suspended — the app only pushes an update when the state changes.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            WorkoutLockScreenView(state: context.state, isStale: context.isStale)
                .padding(16)
                .activityBackgroundTint(Color.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(s.workoutName, systemImage: "figure.strengthtraining.traditional")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkoutClockText(state: s).font(.title3.monospacedDigit().weight(.semibold))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    RestRow(state: s, isStale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: Self.isResting(s, context.isStale) ? "timer" : "figure.strengthtraining.traditional")
            } compactTrailing: {
                Group {
                    if Self.isResting(s, context.isStale), let end = s.restEnd {
                        Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                    } else {
                        WorkoutClockText(state: s)
                    }
                }
                .monospacedDigit()
                .frame(maxWidth: 52)
            } minimal: {
                Image(systemName: Self.isResting(s, context.isStale) ? "timer" : "figure.strengthtraining.traditional")
            }
        }
    }

    static func isResting(_ s: WorkoutActivityAttributes.ContentState, _ isStale: Bool) -> Bool {
        guard s.pausedElapsed == nil, !isStale, let end = s.restEnd else { return false }
        return end > Date()
    }
}

/// Elapsed workout time: ticking while live, frozen while minimized.
private struct WorkoutClockText: View {
    let state: WorkoutActivityAttributes.ContentState
    var body: some View {
        if let paused = state.pausedElapsed {
            Text(Duration.seconds(paused).formatted(.time(pattern: paused >= 3600 ? .hourMinuteSecond : .minuteSecond)))
        } else {
            Text(state.startTime, style: .timer)
        }
    }
}

private struct RestRow: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    var body: some View {
        if state.pausedElapsed != nil {
            Text("Paused · open Drift to resume")
                .font(.caption).foregroundStyle(.secondary)
        } else if WorkoutLiveActivity.isResting(state, isStale), let end = state.restEnd {
            HStack(spacing: 8) {
                Image(systemName: "timer").foregroundStyle(.orange)
                Text("Rest").font(.subheadline.weight(.semibold))
                ProgressView(timerInterval: Date()...max(Date(), end), countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                    .tint(.orange)
                Text(timerInterval: Date()...max(Date(), end), countsDown: true)
                    .font(.title3.monospacedDigit().weight(.bold))
                    .frame(width: 64, alignment: .trailing)
            }
        } else if state.restEnd != nil {
            // Stale: the rest ran out while the app couldn't update.
            Label("Rest over — next set", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
        }
    }
}

private struct WorkoutLockScreenView: View {
    let state: WorkoutActivityAttributes.ContentState
    let isStale: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(state.workoutName, systemImage: "figure.strengthtraining.traditional")
                    .font(.headline).lineLimit(1)
                Spacer()
                WorkoutClockText(state: state)
                    .font(.title2.monospacedDigit().weight(.semibold))
                    .multilineTextAlignment(.trailing)
            }
            RestRow(state: state, isStale: isStale)
        }
        .foregroundStyle(.white)
    }
}
