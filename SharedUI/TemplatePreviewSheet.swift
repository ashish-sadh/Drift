import SwiftUI
import DriftCore

struct TemplatePreviewSheet: View {
    let template: WorkoutTemplate
    let onStartWorkout: (WorkoutTemplate) -> Void
    let onEditTemplate: (WorkoutTemplate) -> Void
    let onDismiss: () -> Void
    let onReload: () -> Void

    #if os(Android)
    // Synchronous per-row DB reads in a view body cross JNI on every body
    // evaluation (#1073) — batch the last weights once off-main instead.
    @State var lastWeights: [String: Double] = [:]
    #endif

    private func lastWeight(for name: String) -> Double? {
        #if os(Android)
        return lastWeights[name]
        #else
        if let w = try? WorkoutService.lastWeight(for: name) { return w }
        return nil
        #endif
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    #if os(Android)
                    // SkipUI's nav bar inside a sheet reserves an ~80dp dead
                    // band above the title (#1089 pattern) — draw the header
                    // as content on Android; iOS keeps the real nav bar.
                    ZStack {
                        Text(template.name).font(.headline)
                        HStack {
                            CloseButton(inContent: true) { onDismiss() }
                            Spacer()
                        }
                    }
                    .padding(.top, 4)
                    #endif
                    let warmups = template.exercises.filter(\.isWarmup)
                    let working = template.exercises.filter { !$0.isWarmup }

                    if !warmups.isEmpty {
                        Text("WARMUP").font(.caption2.weight(.bold)).foregroundStyle(Theme.fatYellow)
                        ForEach(Array(warmups.enumerated()), id: \.offset) { _, ex in
                            NavigationLink {
                                ExerciseDetailView(exerciseName: ex.name, info: ExerciseDatabase.info(for: ex.name))
                            } label: {
                                HStack(spacing: 8) {
                                    ExerciseThumbnail(info: ExerciseDatabase.info(for: ex.name), size: 40)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ex.name).font(.subheadline)
                                        if let notes = ex.notes { Text(notes).font(.caption2).foregroundStyle(Theme.textSecondary).italic() }
                                    }
                                    Spacer()
                                    Text("\(ex.sets) sets").font(.caption2).foregroundStyle(Theme.textTertiary)
                                }
                            }.tint(.primary)
                        }
                        Divider().padding(.vertical, 4)
                    }

                    if !working.isEmpty {
                        Text("EXERCISES").font(.caption2.weight(.bold)).foregroundStyle(Theme.calorieBlue)
                        ForEach(Array(working.enumerated()), id: \.offset) { i, ex in
                            NavigationLink {
                                ExerciseDetailView(exerciseName: ex.name, info: ExerciseDatabase.info(for: ex.name))
                            } label: {
                                HStack(spacing: 8) {
                                    ExerciseThumbnail(info: ExerciseDatabase.info(for: ex.name), size: 40)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ex.name).font(.subheadline)
                                        HStack(spacing: 4) {
                                            Text("\(ex.sets) sets").font(.caption2).foregroundStyle(Theme.textTertiary)
                                            if let lastW = lastWeight(for: ex.name) {
                                                Text("\u{00B7}").font(.caption2).foregroundStyle(Theme.textTertiary)
                                                Text("\(WeightFormatter.plain(Preferences.weightUnit.convertFromLbs(lastW))) \(Preferences.weightUnit.displayName)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.textTertiary)
                                            }
                                            if let notes = ex.notes {
                                                Text("\u{00B7}").font(.caption2).foregroundStyle(Theme.textTertiary)
                                                Text(notes).font(.caption2).foregroundStyle(Theme.textSecondary).italic()
                                            }
                                        }
                                    }
                                    Spacer()
                                    Text("\(ex.restSeconds/60):\(String(format: "%02d", ex.restSeconds%60))")
                                        .font(.caption2.monospacedDigit()).foregroundStyle(Theme.textTertiary)
                                }
                            }.tint(.primary)
                        }
                    }

                    // Actions
                    VStack(spacing: 10) {
                        Button {
                            onStartWorkout(template)
                        } label: {
                            Label("Start Workout", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)

                        // Secondary actions as one row of quiet tiles — three
                        // differently-tinted full-width pills read busy
                        // (operator 2026-12-04: "be modern about layouts").
                        HStack(spacing: 10) {
                            Button {
                                onEditTemplate(template)
                            } label: {
                                TemplateActionTile(title: "Edit", systemImage: sym("pencil"))
                            }
                            .buttonStyle(.plain)

                            Button {
                                if let tid = template.id {
                                    try? WorkoutService.toggleFavorite(id: tid)
                                    onDismiss()
                                    onReload()
                                }
                            } label: {
                                TemplateActionTile(title: template.isFavorite ? "Unfavorite" : "Favorite",
                                                   systemImage: sym(template.isFavorite ? "star.slash" : "star"))
                            }
                            .buttonStyle(.plain)

                            // Friends sharing (#sharing): pushed (not a sheet) so
                            // it never stacks a presentation on this sheet.
                            NavigationLink {
                                ShareTemplateSheet(template: template)
                            } label: {
                                TemplateActionTile(title: "Send", systemImage: sym("paperplane.fill"))
                            }
                            .buttonStyle(.plain)
                        }

                        Button(role: .destructive) {
                            if let tid = template.id {
                                WorkoutService.deleteTemplate(id: tid)
                                onDismiss()
                                onReload()
                            }
                        } label: {
                            Label("Delete Template", systemImage: "trash").font(.caption)
                        }
                        .padding(.top, 4)
                    }
                    .padding(.top, 8)
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24)
            }
            .background(Theme.background)
            #if !os(Android)
            .navigationTitle(template.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton { onDismiss() } }
            }
            #endif
        }
        #if os(Android)
        .task {
            let names = template.exercises.filter { !$0.isWarmup }.map(\.name)
            lastWeights = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    // ONE query for the whole template instead of one per
                    // exercise, each crossing JNI (#1074).
                    continuation.resume(returning: (try? WorkoutService.lastWeights(for: names)) ?? [:])
                }
            }
        }
        #endif
        #if os(Android)
        // SkipUI's medium detent compresses/mislays the content during the
        // entry animation (the operator's "shaky + cut off") — open large.
        .presentationDetents([.large])
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// A compact icon-over-label action in a soft card — the template sheet's
/// secondary actions, one row instead of a stack of tinted pills.
struct TemplateActionTile: View {
    let title: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(height: 22)   // glyphs differ in height; keep tiles even
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.radiusControl))
        .contentShape(Rectangle())
    }
}
