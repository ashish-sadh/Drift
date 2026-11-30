import SwiftUI
import DriftCore

// Fasting tracker (operator request 2026-11-29): a Today card that starts a fast
// in one tap and becomes a live animated ring, plus a full fasting screen with
// plan, start-time edit, history and stats. Encouragement notifications are
// planned by `FastingReminderSync`. Shared verbatim by iOS and Android.
//
// Android notes: no TimelineView on SkipUI — the clock ticks through a `.task`
// loop writing @State; the time edit is ±buttons, not a DatePicker (which is
// iOS-only here); views and state are non-private so Fuse can bridge them.

/// Animated progress ring. Purple while fasting; green with a check once the
/// goal is reached. Gently "breathes" while a fast is running.
struct FastingRing: View {
    let progress: Double
    let reached: Bool
    let active: Bool
    var size: CGFloat = 56
    var lineWidth: CGFloat = 7
    /// The small Today ring shows a check on goal; the big ring already says
    /// "GOAL REACHED" in words and its check would sit on top of the clock.
    var showsCheck: Bool = true

    @State var breathe = false

    var tint: Color { reached ? Theme.deficit : Theme.chartTrend }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.pillBackground, lineWidth: lineWidth)
            // Idle: no arc at all (a round cap at 0% renders as a stray dot).
            if active || progress > 0 {
                Circle()
                    .trim(from: 0, to: min(1, max(0.001, progress)))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.8), value: progress)
            }
            if active {
                // A thin ripple that starts OUTSIDE the track and fades as it
                // grows — never overlapping the track, where a still frame
                // read as a ring already full.
                Circle()
                    .stroke(tint.opacity(0.5), lineWidth: 1.5)
                    .padding(-lineWidth / 2 - 2)
                    .scaleEffect(breathe ? 1.12 : 1.0)
                    .opacity(breathe ? 0 : 0.7)
                    .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false), value: breathe)
            }
            if reached && showsCheck {
                Image(systemName: sym("checkmark"))
                    .font(.system(size: size * 0.3, weight: .bold))
                    .foregroundStyle(Theme.deficit)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.45, dampingFraction: 0.6), value: reached)
        .onAppear { if active { breathe = true } }
    }
}

/// Today-tab card: "Start 16:8" when idle; a live ring + clock while fasting.
struct FastingCard: View {
    @State var session: FastingSession? = nil
    @State var lastFast: FastingSession? = nil
    @State var now = Date()
    @State var showingSheet = false
    @State var planHours = Preferences.fastingPlanHours

    var body: some View {
        Button { showingSheet = true } label: { content }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fasting-card")
            .task {
                reload()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    now = Date()
                }
            }
            .sheet(isPresented: $showingSheet, onDismiss: { reload() }) {
                FastingView(onClose: { showingSheet = false; reload() })
            }
    }

    @ViewBuilder var content: some View {
        HStack(spacing: 14) {
            if let s = session {
                FastingRing(progress: s.progress(now: now), reached: s.reachedGoal(now: now), active: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FASTING · \(FastingPlan(hours: s.targetMinutes / 60).name)")
                        .font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    Text(FastingService.clock(s.elapsed(now: now)))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                    Text(s.reachedGoal(now: now)
                         ? "Goal reached 🎉 · \(FastingStage.at(elapsed: s.elapsed(now: now)).title)"
                         : "\(FastingService.formatHours(s.targetSeconds - s.elapsed(now: now))) left · \(FastingStage.at(elapsed: s.elapsed(now: now)).title)")
                        .font(.caption).foregroundStyle(s.reachedGoal(now: now) ? Theme.deficit : Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: sym("chevron.right"))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
            } else {
                FastingRing(progress: 0, reached: false, active: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FASTING").font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    Text(lastFastLine).font(.subheadline).foregroundStyle(Theme.textPrimary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Button { startNow() } label: {
                    Text("Start \(FastingPlan(hours: planHours).name)")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Theme.ink, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("fasting-start")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    var lastFastLine: String {
        guard let last = lastFast else { return "Track your fasting window" }
        let when = RelativeTime.string(from: last.endDate ?? last.startDate)
        return "Last fast \(FastingService.formatHours(last.elapsed())) · \(when)"
    }

    func reload() {
        planHours = Preferences.fastingPlanHours
        session = try? FastingService.current()
        lastFast = (try? FastingService.history(limit: 1))?.first
        now = Date()
        DriftPlatform.uiRefreshKick?()
    }

    func startNow() {
        guard let s = try? FastingService.start(targetMinutes: planHours * 60) else { return }
        session = s
        DriftPlatform.uiRefreshKick?()
        Task { await FastingActions.afterStart(s) }
    }
}

/// Side effects shared by the card and the screen.
enum FastingActions {
    /// Ask for notification permission at a deliberate moment (the Start tap),
    /// only where scheduling actually works, then plan the reminders.
    @MainActor
    static func afterStart(_ session: FastingSession) async {
        if let n = DriftPlatform.notifier, n.supportsScheduling {
            _ = await n.requestAuthorization()
        }
        await FastingReminderSync.replan(for: session)
    }
}

/// Full fasting screen: big ring, plan, start-time edit, end, stats, history.
struct FastingView: View {
    var onClose: () -> Void = {}

    @State var session: FastingSession? = nil
    @State var history: [FastingSession] = []
    @State var now = Date()
    @State var planHours = Preferences.fastingPlanHours
    @State var confirmingDiscard = false
    @State var endedSummary: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    hero
                    if session != nil { activeControls } else { idleControls }
                    if let endedSummary {
                        Text(endedSummary)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.deficit)
                            .frame(maxWidth: .infinity)
                            .padding(12)
                            .background(Theme.deficitSoft, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
                    }
                    FastingTimeline(elapsed: session.map { $0.elapsed(now: now) },
                                    targetHours: session.map { $0.targetMinutes / 60 } ?? planHours)
                    statsRow
                    historyCard
                    Text("Fasting stages are general information, not medical advice. If you're pregnant, diabetic or on medication, check with your doctor before fasting.")
                        .font(.caption2).foregroundStyle(Theme.textTertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(16)
            }
            .background(Theme.background)
            .navigationTitle("Fasting")
            #if !os(Android)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { onClose() }
                }
            }
        }
        .task {
            reload()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                now = Date()
            }
        }
    }

    // MARK: Hero ring

    var hero: some View {
        let elapsed = session?.elapsed(now: now) ?? 0
        let reached = session?.reachedGoal(now: now) ?? false
        let stage = FastingStage.at(elapsed: elapsed)
        return VStack(spacing: 12) {
            ZStack {
                FastingRing(progress: session?.progress(now: now) ?? 0, reached: reached,
                            active: session != nil, size: 220, lineWidth: 16, showsCheck: false)
                VStack(spacing: 4) {
                    if let s = session {
                        Text(reached ? "GOAL REACHED" : "ELAPSED")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(reached ? Theme.deficit : Theme.textSecondary)
                        Text(FastingService.clock(elapsed))
                            .font(.system(size: 34, weight: .bold).monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                        Text("of \(FastingService.formatHours(s.targetSeconds))")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    } else {
                        Text("Ready").font(.title2.weight(.bold)).foregroundStyle(Theme.textPrimary)
                        Text("\(FastingPlan(hours: planHours).name) plan")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            if session != nil {
                VStack(spacing: 3) {
                    Text(stage.title).font(.headline).foregroundStyle(Theme.textPrimary)
                    Text(stage.detail).font(.caption).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    if let next = FastingStage.next(after: elapsed) {
                        Text("Next: \(next.title) in \(FastingService.formatHours(TimeInterval(next.startHour) * 3600 - elapsed))")
                            .font(.caption2).foregroundStyle(Theme.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    // MARK: Controls

    /// Two rows of four: daily windows, then extended fasts. Eight chips in
    /// one row would squeeze each to an unreadable sliver.
    var planPicker: some View {
        VStack(spacing: 8) {
            planRow(Array(FastingPlan.presets.prefix(4)))
            planRow(Array(FastingPlan.presets.dropFirst(4)))
            customRow
            if FastingPlan(hours: currentHours).isProlonged {
                Text("Fasts longer than 3 days should be done with medical supervision. Drink water, keep electrolytes up, and stop right away if you feel dizzy, faint or unwell.")
                    .font(.caption2.weight(.semibold)).foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if FastingPlan(hours: currentHours).isExtended {
                Text("Extended fasts aren't for everyone. Drink water, keep electrolytes up, and stop if you feel dizzy or unwell. Talk to your doctor first if you have a medical condition.")
                    .font(.caption2).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    func planRow(_ plans: [FastingPlan]) -> some View {
        HStack(spacing: 8) {
            ForEach(plans) { plan in
                Button { setPlan(hours: plan.hours) } label: {
                    Text(plan.name)
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(isSelected(plan) ? Theme.ink : Theme.pillBackground, in: Capsule())
                        .foregroundStyle(isSelected(plan) ? .white : Theme.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    func isSelected(_ plan: FastingPlan) -> Bool { currentHours == plan.hours }

    /// The plan in effect: the running fast's target, else the chosen plan.
    var currentHours: Int { session.map { $0.targetMinutes / 60 } ?? planHours }

    /// Longer than the presets: half-day steps up to 7 days.
    var customRow: some View {
        let isCustom = !FastingPlan.presets.contains { $0.hours == currentHours }
        return HStack(spacing: 10) {
            Text("Custom").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            Spacer()
            stepButton("−", by: -FastingPlan.customStepHours)
            Text(customLabel(currentHours))
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(isCustom ? Theme.textPrimary : Theme.textTertiary)
                .frame(minWidth: 64)
            stepButton("+", by: FastingPlan.customStepHours)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(isCustom ? Theme.accentSoft : Theme.pillBackground.opacity(0.5),
                    in: Capsule())
    }

    /// "96h · 4 days" for whole days past a day, else just "30h".
    func customLabel(_ hours: Int) -> String {
        hours > 24 && hours % 24 == 0 ? "\(hours)h · \(hours / 24)d" : "\(hours)h"
    }

    func stepButton(_ label: String, by delta: Int) -> some View {
        Button {
            let next = FastingPlan.stepped(from: currentHours, by: delta)
            setPlan(hours: next)
        } label: {
            Text(label)
                .font(.headline)
                .frame(width: 36, height: 32)
                .background(Theme.cardBackground, in: Circle())
                .foregroundStyle(Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    func setPlan(hours: Int) {
        planHours = hours
        Preferences.fastingPlanHours = hours
        if session != nil, let s = try? FastingService.updateTarget(minutes: hours * 60) {
            session = s
            Task { await FastingReminderSync.replan(for: s) }
        }
        DriftPlatform.uiRefreshKick?()
    }

    var idleControls: some View {
        VStack(spacing: 12) {
            planPicker
            Button { start() } label: {
                Text("Start fast")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fasting-start-big")
            Text("Started earlier? Start now, then adjust the start time.")
                .font(.caption2).foregroundStyle(Theme.textTertiary)
        }
        .card()
    }

    var activeControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = session {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("STARTED").font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                        Text(Self.dayTimeLabel(s.startDate, now: now))
                            .font(.headline).foregroundStyle(Theme.textPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("GOAL").font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                        Text(Self.dayTimeLabel(s.goalDate, now: now))
                            .font(.headline).foregroundStyle(Theme.textPrimary)
                    }
                }
                HStack(spacing: 8) {
                    shiftButton("−1h", by: -3600)
                    shiftButton("−15m", by: -900)
                    shiftButton("+15m", by: 900)
                }
                planPicker
                Button { end() } label: {
                    Text("End fast")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("fasting-end")
                Button {
                    if confirmingDiscard { discard() } else { confirmingDiscard = true }
                    DriftPlatform.uiRefreshKick?()
                } label: {
                    Text(confirmingDiscard ? "Tap again to discard this fast" : "Discard (started by mistake)")
                        .font(.caption).foregroundStyle(Theme.surplus)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
        }
        .card()
    }

    /// "10:37 AM" when it's today; "Thu 10:37 PM" when it isn't — a 72h
    /// fast's goal (or last night's start) otherwise read as "today".
    static func dayTimeLabel(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return DateFormatters.shortTime.string(from: date)
        }
        return weekdayTime.string(from: date)
    }

    /// Pinned to the local zone: an unpinned DateFormatter is UTC on Android.
    static let weekdayTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEE h:mm a"
        f.timeZone = TimeZone.current
        return f
    }()

    func shiftButton(_ label: String, by seconds: TimeInterval) -> some View {
        Button {
            guard let s = session else { return }
            let target = min(Date(), s.startDate.addingTimeInterval(seconds))
            if let moved = try? FastingService.updateStart(to: target) {
                session = moved
                Task { await FastingReminderSync.replan(for: moved) }
            }
            DriftPlatform.uiRefreshKick?()
        } label: {
            Text(label)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Theme.pillBackground, in: Capsule())
                .foregroundStyle(Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }

    // MARK: Stats + history

    var statsRow: some View {
        let st = FastingService.stats(for: history, now: now)
        return HStack(spacing: 8) {
            statTile("\(st.streakDays)", "day streak")
            statTile(st.completedCount == 0 ? "—" : FastingService.formatHours(st.averageHours * 3600), "average")
            statTile(st.completedCount == 0 ? "—" : FastingService.formatHours(st.longestHours * 3600), "longest")
        }
    }

    func statTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(Theme.textPrimary)
            Text(label).font(.caption2).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    var historyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("RECENT FASTS").sectionHeading()
            if history.isEmpty {
                Text("Your finished fasts will show up here.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(history.prefix(10)) { f in
                    historyRow(f)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    func historyRow(_ f: FastingSession) -> some View {
        let fraction = min(1, f.progress())
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(DateFormatters.dayDisplay.string(from: f.startDate))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(FastingService.formatHours(f.elapsed()))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Text("/ \(FastingService.formatHours(f.targetSeconds))")
                    .font(.caption).foregroundStyle(Theme.textTertiary)
                if f.reachedGoal() {
                    Image(systemName: sym("checkmark.circle.fill"))
                        .font(.caption).foregroundStyle(Theme.deficit)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.pillBackground)
                    Capsule().fill(f.reachedGoal() ? Theme.deficit : Theme.chartTrend)
                        .frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 6)
        }
    }

    // MARK: Actions

    func reload() {
        planHours = Preferences.fastingPlanHours
        session = try? FastingService.current()
        history = (try? FastingService.history(limit: 30)) ?? []
        now = Date()
        DriftPlatform.uiRefreshKick?()
    }

    func start() {
        endedSummary = nil
        guard let s = try? FastingService.start(targetMinutes: planHours * 60) else { return }
        session = s
        DriftPlatform.uiRefreshKick?()
        Task { await FastingActions.afterStart(s) }
    }

    func end() {
        guard let ended = try? FastingService.end() else { return }
        endedSummary = ended.reachedGoal()
            ? "You fasted \(FastingService.formatHours(ended.elapsed())) — goal reached 🎉"
            : "You fasted \(FastingService.formatHours(ended.elapsed())). Every hour counts."
        Task { await FastingReminderSync.clear(for: ended) }
        reload()
    }

    func discard() {
        let current = session
        try? FastingService.discardActive()
        confirmingDiscard = false
        if let current { Task { await FastingReminderSync.clear(for: current) } }
        reload()
    }
}


/// The "what's happening in my body" graphic: a vertical track of fasting
/// stages, each with a badge, its hour mark and a plain-language note. The
/// track fills as you go; the current stage is highlighted ("You're here")
/// and the goal is pinned where it falls. Shown idle too, so people can read
/// what a plan will take them through before they start.
struct FastingTimeline: View {
    /// nil = not fasting (preview of the chosen plan).
    let elapsed: TimeInterval?
    let targetHours: Int

    struct Row: Identifiable {
        let id: String
        let hour: Int
        let stage: FastingStage?   // nil = the goal marker
    }

    /// Stages up to the goal, the goal itself (where it falls between
    /// stages), and one stage past it as a teaser.
    var rows: [Row] {
        let horizon = max(targetHours, Int((elapsed ?? 0) / 3600))
        var out: [Row] = []
        var shownBeyond = false
        for st in FastingStage.all {
            if st.startHour > horizon {
                if shownBeyond { break }
                shownBeyond = true
            }
            out.append(Row(id: "s\(st.startHour)", hour: st.startHour, stage: st))
        }
        if !FastingStage.all.contains(where: { $0.startHour == targetHours }) {
            out.append(Row(id: "goal", hour: targetHours, stage: nil))
        }
        return out.sorted { $0.hour == $1.hour ? $0.stage != nil : $0.hour < $1.hour }
    }

    var currentStageHour: Int? {
        elapsed.map { FastingStage.at(elapsed: $0).startHour }
    }

    func reached(_ hour: Int) -> Bool { (elapsed ?? -1) >= Double(hour) * 3600 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("WHAT'S HAPPENING").sectionHeading()
                .padding(.bottom, 12)
            let all = rows
            ForEach(Array(all.enumerated()), id: \.element.id) { index, row in
                rowView(row, isLast: index == all.count - 1, nextHour: index + 1 < all.count ? all[index + 1].hour : nil)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    func rowView(_ row: Row, isLast: Bool, nextHour: Int?) -> some View {
        let isGoalHour = row.hour == targetHours
        let isCurrent = row.stage != nil && row.hour == currentStageHour
        let beyondGoal = row.hour > targetHours
        let done = reached(row.hour)
        // The connector below this row fills once the NEXT row is reached.
        let segmentDone = nextHour.map(reached) ?? false
        return HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .fill(done ? (row.stage == nil ? Theme.deficit : Theme.chartTrend).opacity(0.18) : Theme.pillBackground)
                    Circle()
                        .stroke(isCurrent ? Theme.chartTrend : (isGoalHour ? Theme.deficit : Color.clear), lineWidth: 2)
                    Text(row.stage?.emoji ?? "🎯").font(.system(size: 17))
                }
                .frame(width: 38, height: 38)
                if !isLast {
                    Rectangle()
                        .fill(segmentDone ? Theme.chartTrend : Theme.pillBackground)
                        .frame(width: 3)
                        .frame(minHeight: 22)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 38)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(row.hour == 0 ? "Start" : "\(row.hour)h")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                    if isCurrent {
                        tag("You're here", Theme.chartTrend)
                    }
                    if isGoalHour {
                        tag(done ? "Goal ✓" : "Your goal", Theme.deficit)
                    } else if beyondGoal && row.stage != nil {
                        tag("Beyond your goal", Theme.textTertiary)
                    }
                }
                Text(row.stage?.title ?? "Goal — \(FastingPlan(hours: targetHours).name)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(beyondGoal ? Theme.textSecondary : Theme.textPrimary)
                if let detail = row.stage?.detail {
                    Text(detail)
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.bottom, isLast ? 0 : 14)
            Spacer(minLength: 0)
        }
        .opacity(beyondGoal && !done ? 0.75 : 1)
    }

    func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}
