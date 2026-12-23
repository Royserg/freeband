import SwiftUI

extension HealthHistory {
    func movement(_ kind: ScoreKind, on day: DayKey) -> ScoreChange? {
        guard let now = result(day), let before = result(day.adding(days: -1)) else { return nil }
        switch kind {
        case .recovery:
            func inputs(_ result: DayScoreResult) -> [ScoreChange.Input] {
                result.recovery.contributors.map { .init($0.name.rawValue, $0.weight, $0.subscore) }
            }
            return ScoreChange(before: inputs(before), now: inputs(now))
        case .sleep:
            func inputs(_ result: DayScoreResult) -> [ScoreChange.Input] {
                result.sleep.contributors.map { .init($0.name.rawValue, $0.weight, $0.subscore) }
            }
            return ScoreChange(before: inputs(before), now: inputs(now), durationLead: SleepScore.durationLead)
        case .strain: return nil
        }
    }
}

private extension ScoreChange.Effect {
    var title: String {
        id == "durationLimit" ? String(localized: "Sleep duration limit") : ContributorName.name(id)
    }

    var amount: String {
        points.formatted(.number.sign(strategy: .always()).precision(.fractionLength(1)))
    }
}

struct RecoveryMovement: View {
    let history: HealthHistory
    let day: DayKey

    var body: some View {
        if let now = history.score(.recovery, day), let then = history.score(.recovery, day.adding(days: -1)),
           now != then, let lead = history.movement(.recovery, on: day)?.effects.first {
            PixelDivider()
            NavigationLink(value: Route.score(.recovery, day: day.index)) {
                HStack(spacing: FBSpace.xs) {
                    PixelIcon(now > then ? .arrowUpRight : .arrowDownRight, size: 24)
                    VStack(alignment: .leading, spacing: FBSpace.xxs) {
                        let delta = Int(now - then)
                        Text(delta > 0 ? String(localized: "Recovery rose by \(delta) points")
                                       : String(localized: "Recovery fell by \(abs(delta)) points"))
                            .textStyle(.subhead).foregroundStyle(.textPrimary)
                        Text("Largest effect · \(lead.title) \(lead.amount) pts")
                            .textStyle(.caption).foregroundStyle(.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    PixelIcon(.chevronRight, size: 12).foregroundStyle(.textSecondary)
                }
                .frame(minHeight: FBSize.minTarget)
                .contentShape(Rectangle())
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
        }
    }
}

struct ScoreMovement: View {
    let history: HealthHistory
    let day: DayKey
    let kind: ScoreKind

    var body: some View {
        let previous = day.adding(days: -1)
        if kind != .strain || day < DayKey.current(),
           let now = history.score(kind, day), let before = history.score(kind, previous) {
            Card {
                VStack(alignment: .leading, spacing: FBSpace.s) {
                    SectionHeader(title: String(localized: "Change since the previous day"),
                                  trailing: "\(kind.format(before)) → \(kind.format(now))")
                    if kind == .strain {
                        if let current = history.activeMinutes(day), let prior = history.activeMinutes(previous) {
                            Text("Active minutes · \(prior) → \(current)").textStyle(.subhead).foregroundStyle(.textBody)
                        }
                    } else if let change = history.movement(kind, on: day) {
                        let maximum = max(1, abs(change.effects.first?.points ?? 0))
                        ForEach(change.effects) { effect in
                            contribution(effect, maximum: maximum)
                        }
                        Footnote(change.effects.isEmpty ? String(localized: "No meaningful change in the recorded inputs.")
                                 : String(localized: "Contributions in score points. Totals can differ slightly due to rounding."))
                    } else {
                        Footnote(String(localized: "The available inputs changed. Their individual contributions can’t be compared."))
                    }
                }
            }
        }
    }

    private func contribution(_ effect: ScoreChange.Effect, maximum: Double) -> some View {
        VStack(alignment: .leading, spacing: FBSpace.xxs) {
            HStack(alignment: .firstTextBaseline) {
                Text(effect.title).textStyle(.subhead).foregroundStyle(.textBody)
                Spacer(minLength: FBSpace.xs)
                Text(effect.amount).textStyle(.figureS).foregroundStyle(.textPrimary).fixedSize()
            }
            GeometryReader { geo in
                let half = PixelMarks.snap(geo.size.width / 2)
                let length = max(PixelMarks.cell, PixelMarks.snap(half * CGFloat(abs(effect.points) / maximum)))
                ZStack(alignment: .leading) {
                    Rectangle().fill(PixelColor.faint).frame(height: 6)
                    Rectangle().fill(PixelColor.ink)
                        .frame(width: length, height: 6)
                        .offset(x: effect.points < 0 ? half - length : half)
                    Rectangle().fill(PixelColor.dim).frame(width: PixelMarks.cell).offset(x: half)
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
