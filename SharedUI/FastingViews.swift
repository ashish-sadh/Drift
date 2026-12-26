import SwiftUI
import DriftCore
import Observation  // @Observable — not re-exported by Foundation on the Android Swift SDK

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

/// Today-tab card: streak + "finish eating by…" + Start when idle; a live ring
/// + clock while fasting.
struct FastingCard: View {
    @State var session: FastingSession? = nil
    @State var lastFast: FastingSession? = nil
    @State var now = Date()
    @State var showingSheet = false
    @State var planHours = Preferences.fastingPlanHours
    @State var streakDays = 0
    @State var firstMealMinute = FastingProgress.defaultFirstMealMinute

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
                FastingView()
            }
            // A fast ended from the "logged food" bar — stop the ticking ring.
            // Fuse has no Combine onReceive, so Android re-reads on reappear.
            #if os(Android)
            .onAppear { reload() }
            #else
            .onReceive(NotificationCenter.default.publisher(for: .fastingChanged)) { _ in reload() }
            #endif
    }

    @ViewBuilder var content: some View {
        HStack(spacing: 14) {
            if let s = session {
                FastingRing(progress: s.progress(now: now), reached: s.reachedGoal(now: now), active: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("FASTING · \(s.targetMinutes / 60)h" + (streakDays > 0 ? "  🔥 \(streakDays)" : ""))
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
                    Text(streakDays > 0 ? "🔥 \(streakDays)-DAY STREAK" : "FASTING")
                        .font(.caption2.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    Text(idleLine).font(.subheadline).foregroundStyle(Theme.textPrimary).lineLimit(2)
                }
                Spacer(minLength: 4)
                Button { startNow() } label: {
                    Text("Start \(planHours)h")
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

    /// The eat-by tip while it's still ahead today; otherwise the last fast.
    var idleLine: String {
        let by = FastingProgress.finishEatingBy(targetHours: planHours, firstMealMinute: firstMealMinute, now: now)
        if by > now, Calendar.current.isDate(by, inSameDayAs: now) {
            return "Finish eating by \(DateFormatters.shortTime.string(from: by)) for \(planHours)h"
        }
        guard let last = lastFast else { return "Track your fasting window" }
        let when = RelativeTime.string(from: last.endDate ?? last.startDate)
        return "Last fast \(FastingService.formatHours(last.elapsed())) · \(when)"
    }

    func reload() {
        planHours = Preferences.fastingPlanHours
        session = try? FastingService.current()
        let history = (try? FastingService.history(limit: 60)) ?? []
        lastFast = history.first
        streakDays = FastingProgress.streak(history: history).days
        firstMealMinute = FastingReminderSync.typicalFirstMealMinute() ?? FastingProgress.defaultFirstMealMinute
        now = Date()
        DriftPlatform.uiRefreshKick?()
        // Keep tonight's "kitchen closes in an hour" nudge current.
        let level = planHours, meal = firstMealMinute, fasting = session != nil
        Task { await FastingReminderSync.planKitchenNudge(levelHours: level, firstMealMinute: meal, fasting: fasting) }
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
        // Fasting now — tonight's "kitchen closes" nudge no longer applies.
        await FastingReminderSync.planKitchenNudge(levelHours: session.targetMinutes / 60,
                                                   firstMealMinute: FastingProgress.defaultFirstMealMinute,
                                                   fasting: true)
    }
}

/// Full fasting screen (redesigned 2026-12-01 — "the options are too busy"):
/// the ring, a celebration / level-up moment when earned, the streak + week
/// chain + level ladder + badges, a timing tip, and two quiet rows (Started ›,
/// Goal ›) that open focused pickers — instead of 3 shift buttons, 8 plan chips
/// and a stepper all on screen at once.
struct FastingView: View {
    @State var session: FastingSession? = nil
    @State var history: [FastingSession] = []
    @State var now = Date()
    @State var planHours = Preferences.fastingPlanHours
    @State var goalHours = Preferences.fastingGoalHours
    @State var levelSince: Date? = Preferences.fastingLevelSince
    @State var firstMealMinute = FastingProgress.defaultFirstMealMinute
    /// false = too little diary data; the tip says "assuming", not "you usually".
    @State var mealTimeFromLog = false
    @State var confirmingDiscard = false
    @State var celebration: String? = nil
    @State var streakBump = false
    @State var showingGoalPicker = false
    @State var showingStartEditor = false
    /// Ending a fast that ran well past its goal — "when did it really end?"
    @State var endChoices: [FastingEndOption] = []
    @State var showingEndChooser = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    hero
                    if let celebration { celebrationBanner(celebration) }
                    if let next = levelUpTarget, session == nil { levelUpBanner(next) }
                    progressCard
                    tipCard
                    controlsCard
                    FastingTimeline(elapsed: session.map { $0.elapsed(now: now) }, targetHours: currentHours)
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
        }
        // Swipe down to close (tenet 15) — no "Done" pill that only dismisses.
        #if !os(Android)
        .presentationDragIndicator(.visible)
        #endif
        .sheet(isPresented: $showingGoalPicker) {
            FastingGoalPicker(hours: currentHours, goalHours: goalHours, levelHours: planHours,
                              onUse: { hours, goal in
                                  setGoal(goal)
                                  setLevel(hours)
                                  showingGoalPicker = false
                              })
        }
        .sheet(isPresented: $showingStartEditor) {
            FastingTimeEditor(title: "When did you start?", time: session?.startDate ?? Date(),
                              earliest: Date().addingTimeInterval(-7 * 86_400),
                              onSave: { moveStart(to: $0); showingStartEditor = false })
        }
        .sheet(isPresented: $showingEndChooser) {
            if let s = session {
                FastingEndChooser(fast: s, options: endChoices) { at in
                    showingEndChooser = false
                    end(at: at)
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

    /// The goal in effect: the running fast's target, else your level.
    var currentHours: Int { session.map { $0.targetMinutes / 60 } ?? planHours }

    var levelUpTarget: Int? {
        FastingProgress.levelUpSuggestion(history: history, levelHours: planHours,
                                          goalHours: goalHours, levelSince: levelSince)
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
                        Text("Your level · \(planHours)h")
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

    // MARK: Moments

    func celebrationBanner(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.deficit)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(14)
            .background(Theme.deficitSoft, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
            .transition(.scale.combined(with: .opacity))
    }

    /// The nudge up the ladder — offered, never imposed.
    func levelUpBanner(_ next: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("🚀 You've hit \(planHours)h \(FastingProgress.fastsPerLevel) times. Ready for \(next)h?")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
            Text("One more hour, at your pace — you can always step back.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 10) {
                Button { setLevel(next) } label: {
                    Text("Step up to \(next)h").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Theme.ink, in: Capsule()).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("fasting-level-up")
                Button {
                    Preferences.fastingLevelSince = Date()
                    levelSince = Preferences.fastingLevelSince
                    DriftPlatform.uiRefreshKick?()
                } label: {
                    Text("Not yet").font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                        .background(Theme.pillBackground, in: Capsule()).foregroundStyle(Theme.textPrimary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
    }

    // MARK: Streak · week · ladder · badges

    var progressCard: some View {
        let streak = FastingProgress.streak(history: history, now: now)
        let week = FastingProgress.week(history: history, now: now)
        let earned = Set(FastingProgress.badges(history: history))
        let hits = FastingProgress.hitsAtLevel(history: history, levelHours: planHours, levelSince: levelSince)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("🔥").font(.title2)
                Text("\(streak.days)")
                    .font(.system(size: 34, weight: .bold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .scaleEffect(streakBump ? 1.3 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.45), value: streakBump)
                Text("day streak").font(.subheadline).foregroundStyle(Theme.textSecondary)
                Spacer()
            }
            HStack(spacing: 0) {
                ForEach(Array(week.enumerated()), id: \.offset) { _, d in
                    weekDot(d.day, d.state).frame(maxWidth: .infinity)
                }
            }
            if week.contains(where: { $0.state == .rest }) {
                Text("❄️ Rest day used this week — one per week keeps your streak alive.")
                    .font(.caption2).foregroundStyle(Theme.textTertiary)
            }
            ladder(hits: hits)
            HStack(spacing: 0) {
                ForEach(FastingBadge.allCases) { b in
                    VStack(spacing: 3) {
                        Text(b.emoji).font(.title3)
                            .frame(width: 38, height: 38)
                            .background(earned.contains(b) ? Theme.accentSoft : Theme.pillBackground, in: Circle())
                            .opacity(earned.contains(b) ? 1 : 0.35)
                        Text(b.shortLabel).font(.system(size: 9, weight: .medium))
                            .foregroundStyle(earned.contains(b) ? Theme.textSecondary : Theme.textQuaternary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(Text(b.title + (earned.contains(b) ? ", earned" : ", locked")))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    func weekDot(_ day: Date, _ state: FastingDayState) -> some View {
        VStack(spacing: 5) {
            Text(Self.weekdayLetter.string(from: day))
                .font(.caption2.weight(.semibold)).foregroundStyle(Theme.textTertiary)
            ZStack {
                switch state {
                case .done:
                    Circle().fill(Theme.deficit)
                    Image(systemName: sym("checkmark")).font(.caption.weight(.bold)).foregroundStyle(.white)
                case .rest:
                    Circle().fill(Theme.pillBackground)
                    Text("❄️").font(.caption)
                case .pending:
                    Circle().stroke(Theme.chartTrend, lineWidth: 2)
                case .missed:
                    Circle().stroke(Theme.textQuaternary, lineWidth: 1.5)
                case .future:
                    Circle().stroke(Theme.separator, lineWidth: 1.5)
                }
            }
            .frame(width: 28, height: 28)
        }
    }

    static let weekdayLetter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "EEEEE"
        f.timeZone = TimeZone.current   // unpinned is UTC on Android
        return f
    }()

    /// Where you are on the way from your starting level to your goal.
    func ladder(hits: Int) -> some View {
        let start = min(Preferences.fastingStartHours, planHours)
        let progress = FastingProgress.ladderProgress(levelHours: planHours, startHours: start, goalHours: goalHours)
        let caption: String = planHours >= goalHours
            ? "Goal level reached — keep it steady 💪"
            : "\(max(0, FastingProgress.fastsPerLevel - hits)) more \(planHours)h fast\(FastingProgress.fastsPerLevel - hits == 1 ? "" : "s") to unlock \(planHours + 1)h"
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Level \(planHours)h").font(.caption.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                Spacer()
                Text("Goal \(goalHours)h").font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.pillBackground)
                    Capsule().fill(Theme.chartTrend).frame(width: max(8, geo.size.width * progress))
                }
            }
            .frame(height: 8)
            Text(caption).font(.caption2).foregroundStyle(Theme.textTertiary)
        }
    }

    // MARK: Tip

    var tipCard: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(tip.icon).font(.title3)
            Text(tip.text).font(.subheadline).foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    var tip: (icon: String, text: String) {
        if let s = session {
            if s.reachedGoal(now: now) {
                return planHours < goalHours
                    ? ("🎉", "Goal reached — eat whenever you're ready. Every extra hour moves you toward \(goalHours)h.")
                    : ("🎉", "Goal reached — eat whenever you're ready.")
            }
            return ("⏳", "Break your fast after \(Self.dayTimeLabel(s.goalDate, now: now)). Water, black coffee and plain tea are fine.")
        }
        let by = FastingProgress.finishEatingBy(targetHours: planHours, firstMealMinute: firstMealMinute, now: now)
        let meal = Self.timeOnly(minute: firstMealMinute)
        if by > now {
            let basis = mealTimeFromLog ? "you usually have breakfast around \(meal)" : "assuming breakfast around \(meal)"
            return ("🍽️", "To hit \(planHours)h, finish eating by \(Self.dayTimeLabel(by, now: now)) — \(basis).")
        }
        return ("⏱️", "Start now and you can eat again at \(Self.dayTimeLabel(now.addingTimeInterval(Double(planHours) * 3600), now: now)).")
    }

    static func timeOnly(minute: Int) -> String {
        var c = DateComponents(); c.hour = minute / 60; c.minute = minute % 60
        let d = Calendar.current.date(from: c) ?? Date()
        return DateFormatters.shortTime.string(from: d)
    }

    // MARK: Controls

    var controlsCard: some View {
        VStack(spacing: 0) {
            if let s = session {
                settingRow("Started", Self.dayTimeLabel(s.startDate, now: now), id: "fasting-started-row") {
                    showingStartEditor = true
                }
                Divider()
            }
            settingRow("Goal", goalLabel, id: "fasting-goal-row") { showingGoalPicker = true }
            if FastingPlan(hours: currentHours).isProlonged {
                Text("Fasts longer than 3 days should be done with medical supervision.")
                    .font(.caption2.weight(.semibold)).foregroundStyle(Theme.warn)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            Button { session == nil ? start() : requestEnd() } label: {
                Text(session == nil ? "Start \(planHours)h fast" : "End fast")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .accessibilityIdentifier(session == nil ? "fasting-start-big" : "fasting-end")
            if session != nil {
                Button {
                    if confirmingDiscard { discard() } else { confirmingDiscard = true }
                    DriftPlatform.uiRefreshKick?()
                } label: {
                    Text(confirmingDiscard ? "Tap again to discard this fast" : "Discard (started by mistake)")
                        .font(.caption).foregroundStyle(Theme.surplus)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
        }
        .card()
    }

    var goalLabel: String {
        let base = "\(currentHours)h"
        return currentHours == planHours ? "\(base) · your level" : base
    }

    func settingRow(_ label: String, _ value: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).font(.subheadline).foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                Image(systemName: sym("chevron.right")).font(.caption.weight(.semibold)).foregroundStyle(Theme.textTertiary)
            }
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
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

    // MARK: History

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
        goalHours = Preferences.fastingGoalHours
        levelSince = Preferences.fastingLevelSince
        session = try? FastingService.current()
        history = (try? FastingService.history(limit: 60)) ?? []
        let learned = FastingReminderSync.typicalFirstMealMinute()
        mealTimeFromLog = learned != nil
        firstMealMinute = learned ?? FastingProgress.defaultFirstMealMinute
        now = Date()
        DriftPlatform.uiRefreshKick?()
    }

    func start() {
        celebration = nil
        guard let s = try? FastingService.start(targetMinutes: planHours * 60) else { return }
        session = s
        DriftPlatform.uiRefreshKick?()
        Task { await FastingActions.afterStart(s) }
    }

    /// End now — unless the fast ran well past its goal, which usually means
    /// you forgot to end it: then ask when it really ended (first food logged,
    /// the goal moment, now, or a time you pick) so the record is right.
    func requestEnd() {
        guard let s = session, FastingEndChoice.isOverdue(s) else { end(); return }
        endChoices = FastingEndChoice.options(for: s, firstMeal: FastingEndChoice.firstMeal(after: s.startDate))
        showingEndChooser = true
    }

    func end(at endTime: Date = Date()) {
        let before = history
        let streakBefore = FastingProgress.streak(history: before, now: Date()).days
        guard let ended = try? FastingService.end(at: endTime) else { return }
        Task {
            await FastingReminderSync.clear(for: ended)
            await FastingReminderSync.planKitchenNudge(levelHours: planHours, firstMealMinute: firstMealMinute, fasting: false)
        }
        reload()
        let streak = FastingProgress.streak(history: history, now: Date()).days
        let badges = FastingProgress.newBadges(before: before, after: history)
        var lines: [String] = []
        if ended.reachedGoal() {
            lines.append("🎉 \(FastingService.formatHours(ended.elapsed())) — goal reached!")
            if streak > streakBefore { lines.append("🔥 \(streak)-day streak") }
        } else {
            lines.append("You fasted \(FastingService.formatHours(ended.elapsed())). Every hour counts.")
        }
        for b in badges { lines.append("New badge: \(b.emoji) \(b.title)") }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) {
            celebration = lines.joined(separator: "\n")
        }
        if streak > streakBefore {
            streakBump = true
            Task { try? await Task.sleep(nanoseconds: 450_000_000); streakBump = false; DriftPlatform.uiRefreshKick?() }
        }
        DriftPlatform.uiRefreshKick?()
    }

    func discard() {
        let current = session
        try? FastingService.discardActive()
        confirmingDiscard = false
        if let current { Task { await FastingReminderSync.clear(for: current) } }
        reload()
    }

    /// Change your level (the goal fasts are measured against). If a fast is
    /// running, it adopts the new goal too.
    func setLevel(_ hours: Int) {
        guard hours != planHours || session.map({ $0.targetMinutes / 60 != hours }) == true else { return }
        if hours != planHours {
            Preferences.fastingPlanHours = hours
            planHours = hours
            levelSince = Preferences.fastingLevelSince
        }
        if session != nil, let s = try? FastingService.updateTarget(minutes: hours * 60) {
            session = s
            Task { await FastingReminderSync.replan(for: s) }
        } else {
            Task { await FastingReminderSync.planKitchenNudge(levelHours: hours, firstMealMinute: firstMealMinute, fasting: false) }
        }
        DriftPlatform.uiRefreshKick?()
    }

    func setGoal(_ hours: Int) {
        guard hours != goalHours else { return }
        Preferences.fastingGoalHours = hours
        goalHours = hours
    }

    func moveStart(to date: Date) {
        guard let moved = try? FastingService.updateStart(to: min(date, Date())) else { return }
        session = moved
        Task { await FastingReminderSync.replan(for: moved) }
        DriftPlatform.uiRefreshKick?()
    }
}

extension FastingBadge {
    /// Two-word label under the badge circle.
    var shortLabel: String {
        switch self {
        case .firstFast: return "First"
        case .streak3: return "3 days"
        case .streak7: return "7 days"
        case .streak14: return "14 days"
        case .streak30: return "30 days"
        case .first16h: return "16h"
        case .first24h: return "24h"
        }
    }
}

/// Focused goal picker — the one place the plan options live. A big −/+ with
/// 1-hour steps (half-days past 24h), a few quick picks, and the long-term goal
/// the level ladder heads toward.
struct FastingGoalPicker: View {
    @State var hours: Int
    @State var goalHours: Int
    let levelHours: Int
    let onUse: (Int, Int) -> Void

    init(hours: Int, goalHours: Int, levelHours: Int, onUse: @escaping (Int, Int) -> Void) {
        _hours = State(initialValue: hours)
        _goalHours = State(initialValue: goalHours)
        self.levelHours = levelHours
        self.onUse = onUse
    }

    static let quickPicks = [12, 14, 16, 18, 20, 24, 36, 48]

    var body: some View {
        VStack(spacing: 22) {
            Text("Fasting goal").font(.headline).foregroundStyle(Theme.textPrimary).padding(.top, 18)
            HStack(spacing: 28) {
                circleButton("−") { hours = FastingPlan.nextHours(from: hours, up: false) }
                VStack(spacing: 2) {
                    Text("\(hours)h").font(.system(size: 48, weight: .bold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                }
                .frame(minWidth: 120)
                circleButton("+") { hours = FastingPlan.nextHours(from: hours, up: true) }
            }
            HStack(spacing: 6) {
                ForEach(Self.quickPicks, id: \.self) { h in
                    Button { hours = h; DriftPlatform.uiRefreshKick?() } label: {
                        Text("\(h)").font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(h == hours ? Theme.ink : Theme.pillBackground, in: Capsule())
                            .foregroundStyle(h == hours ? .white : Theme.textPrimary)
                    }
                    .buttonStyle(.plain)
                }
            }
            if FastingPlan(hours: hours).isExtended {
                Text(FastingPlan(hours: hours).isProlonged
                     ? "Fasts longer than 3 days should be done with medical supervision."
                     : "Extended fasts aren't for everyone — drink water, keep electrolytes up, stop if you feel unwell.")
                    .font(.caption2).foregroundStyle(FastingPlan(hours: hours).isProlonged ? Theme.warn : Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Long-term goal").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    Text("Drift suggests stepping up toward this").font(.caption2).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                circleButton("−", small: true) { goalHours = max(12, goalHours - 1) }
                Text("\(goalHours)h").font(.subheadline.weight(.bold).monospacedDigit()).frame(minWidth: 40)
                circleButton("+", small: true) { goalHours = min(24, goalHours + 1) }
            }
            .padding(12)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
            Button { onUse(hours, goalHours) } label: {
                Text("Use \(hours)h").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fasting-goal-use")
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(Theme.background)
        #if !os(Android)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #endif
    }

    var subtitle: String {
        if hours == levelHours { return "your level" }
        if hours < 24 { return "\(hours):\(24 - hours) · \(hours > levelHours ? "above" : "below") your level" }
        return hours % 24 == 0 ? "\(hours / 24) day\(hours == 24 ? "" : "s")" : "extended"
    }

    func circleButton(_ label: String, small: Bool = false, action: @escaping () -> Void) -> some View {
        Button { action(); DriftPlatform.uiRefreshKick?() } label: {
            Text(label).font(small ? .headline : .title2.weight(.semibold))
                .frame(width: small ? 32 : 52, height: small ? 32 : 52)
                .background(Theme.pillBackground, in: Circle())
                .foregroundStyle(Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }
}

/// Pick a moment — a time wheel on iOS; ±steps on Android, where SkipUI has no
/// wheel DatePicker. Used for "when did you start?" and "when did it end?".
struct FastingTimeEditor: View {
    let title: String
    let earliest: Date
    @State var time: Date
    let onSave: (Date) -> Void

    init(title: String, time: Date, earliest: Date, onSave: @escaping (Date) -> Void) {
        self.title = title
        self.earliest = earliest
        _time = State(initialValue: time)
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 18) {
            Text(title).font(.headline).foregroundStyle(Theme.textPrimary).padding(.top, 18)
            #if os(Android)
            Text(FastingView.dayTimeLabel(time, now: Date()))
                .font(.system(size: 34, weight: .bold).monospacedDigit())
            HStack(spacing: 10) {
                shift("−1h", -3600); shift("−15m", -900); shift("+15m", 900); shift("+1h", 3600)
            }
            #else
            DatePicker("", selection: $time, in: earliest...Date(),
                       displayedComponents: [.date, .hourAndMinute])
                .datePickerStyle(.wheel)
                .labelsHidden()
            #endif
            Button { onSave(time) } label: {
                Text("Save").font(.headline)
                    .frame(maxWidth: .infinity).padding(.vertical, 14)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .background(Theme.background)
        #if !os(Android)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #endif
    }

    func shift(_ label: String, _ seconds: TimeInterval) -> some View {
        Button {
            time = min(Date(), max(earliest, time.addingTimeInterval(seconds)))
            DriftPlatform.uiRefreshKick?()
        } label: {
            Text(label).font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Theme.pillBackground, in: Capsule())
                .foregroundStyle(Theme.textPrimary)
        }
        .buttonStyle(.plain)
    }
}

/// "Forgot to end it?" — shown when ending a fast that ran well past its goal.
/// One tap on the likely answer (first food you logged, the goal moment, now)
/// ends it there; "Another time" opens the picker. Each row shows the fast
/// length that choice records, so the effect is obvious before tapping.
struct FastingEndChooser: View {
    let fast: FastingSession
    let options: [FastingEndOption]
    let onPick: (Date) -> Void
    @State var pickingTime = false

    var body: some View {
        if pickingTime {
            FastingTimeEditor(title: "When did your fast end?", time: Date(),
                              earliest: fast.startDate, onSave: onPick)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Forgot to end it?").font(.title3.weight(.bold)).foregroundStyle(Theme.textPrimary)
                    Text("You're \(FastingService.formatHours(fast.elapsed())) in — past your \(fast.targetMinutes / 60)h goal. When did your fast end?")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 20)
                VStack(spacing: 8) {
                    ForEach(options) { o in optionRow(o) }
                    Button { pickingTime = true; DriftPlatform.uiRefreshKick?() } label: {
                        Text("Another time…").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .background(Theme.background)
            #if !os(Android)
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
            #endif
        }
    }

    func optionRow(_ o: FastingEndOption) -> some View {
        Button { onPick(o.date) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(o)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    Text(Self.subtitle(o)).font(.caption).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Text(FastingService.formatHours(o.date.timeIntervalSince(fast.startDate)))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .foregroundStyle(o.date.timeIntervalSince(fast.startDate) >= fast.targetSeconds ? Theme.deficit : Theme.textSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    static func title(_ o: FastingEndOption) -> String {
        switch o.kind {
        case .firstMeal: return "When I ate"
        case .goal: return "When I hit my goal"
        case .now: return "Just now"
        }
    }

    static func subtitle(_ o: FastingEndOption) -> String {
        let t = FastingView.dayTimeLabel(o.date, now: Date())
        if let d = o.detail { return "\(d) · \(t)" }
        return t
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

/// "You just logged food — end your fast?" state (operator 2026-12-01).
/// Fed by `FastingFoodGuard` from every diary write; shown as a bar above the
/// tab bar (not an alert — logging usually happens inside a sheet, where an
/// alert would be swallowed; the bar is waiting when the sheet closes).
@MainActor
@Observable
final class FastingEndPrompt {
    static let shared = FastingEndPrompt()

    /// The fast to offer ending, and when the food was eaten.
    var pending: (fast: FastingSession, eatenAt: Date)?
    /// "Keep fasting" for this fast — don't ask again until the next one.
    var dismissedFastID: Int64?

    private init() {
        FastingFoodGuard.onFoodLoggedDuringFast = { [weak self] fast, eatenAt in
            guard let self, fast.id != self.dismissedFastID else { return }
            // Keep the EARLIEST meal: the fast ended when you first ate.
            if let p = self.pending, p.fast.id == fast.id, p.eatenAt <= eatenAt { return }
            self.pending = (fast, eatenAt)
            DriftPlatform.uiRefreshKick?()
        }
    }

    func endFast() {
        guard let p = pending else { return }
        pending = nil
        if let ended = try? FastingService.end(at: p.eatenAt) {
            NotificationCenter.default.post(name: .fastingChanged, object: nil)
            Task {
                await FastingReminderSync.clear(for: ended)
                await FastingReminderSync.planKitchenNudge(
                    levelHours: Preferences.fastingPlanHours,
                    firstMealMinute: FastingReminderSync.typicalFirstMealMinute() ?? FastingProgress.defaultFirstMealMinute,
                    fasting: false)
            }
        }
        DriftPlatform.uiRefreshKick?()
    }

    func keepFasting() {
        dismissedFastID = pending?.fast.id
        pending = nil
        DriftPlatform.uiRefreshKick?()
    }
}

/// The root-level bar for `FastingEndPrompt`. Constructing it (at app launch,
/// in each platform's root) is what installs the food-logged hook.
struct FastingEndPromptBar: View {
    var prompt = FastingEndPrompt.shared

    var body: some View {
        if let p = prompt.pending {
            let fasted = p.eatenAt.timeIntervalSince(p.fast.startDate)
            let reached = fasted >= p.fast.targetSeconds
            VStack(alignment: .leading, spacing: 10) {
                Text(reached
                     ? "🎉 You fasted \(FastingService.formatHours(fasted)) — goal reached! End your fast?"
                     : "You logged food \(FastingService.formatHours(fasted)) into your fast. End it now?")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { prompt.endFast() } label: {
                        Text("End fast").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(.white, in: Capsule()).foregroundStyle(Theme.ink)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("fasting-end-prompt-end")
                    Button { prompt.keepFasting() } label: {
                        Text("Keep fasting").font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(.white.opacity(0.15), in: Capsule()).foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("fasting-end-prompt-keep")
                }
            }
            .padding(14)
            .background(Theme.ink, in: RoundedRectangle(cornerRadius: Theme.radiusChip))
            .shadowSoft()
            .padding(.bottom, 8)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

extension Notification.Name {
    /// A fast started/ended outside the fasting screens (e.g. the end-fast bar).
    static let fastingChanged = Notification.Name("drift.fastingChanged")
}
