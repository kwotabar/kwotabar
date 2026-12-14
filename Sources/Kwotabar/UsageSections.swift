import SwiftUI
import KwotabarCore

// The sections shown in both the popover and the dashboard.

struct DuetCard: View {
    let snapshot: UsageSnapshot
    let now: Date
    let promotionOver: Bool
    var amounts: AmountStyle = .left

    var body: some View {
        Card {
            SectionTitle(text: "Claude Duet credit", systemImage: "sparkles")
            if let d = snapshot.duet {
                content(d)
            } else {
                Text(promotionOver ? "The Claude Duet promotion has ended" : "Couldn't find Duet credit in Claude's data")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func content(_ d: DuetCredit) -> some View {
        if let amount = d.weeklyAmount(amounts), let limit = d.limit {
            MoneyHeadline(amount: Fmt.money(amount), detail: "\(amounts.word) of \(Fmt.money(limit))")
            if let f = d.weeklyFraction, let fill = d.weeklyFill(amounts) {
                UsageBar(fraction: fill, level: snapshot.meter.level(forPercentUsed: f * 100), meaning: amounts.word)
            }
        } else {
            Text("Couldn't read the Duet amounts").font(.callout).foregroundStyle(.secondary)
        }
        CaptionPair(leading: d.weeklyAmount(amounts.opposite).map { "\(Fmt.money($0)) \(amounts.opposite.word)" } ?? "",
                    trailing: d.resetsAt.map { "Resets \(Fmt.weekdayTime($0)) · \(Fmt.countdown(to: $0, now: now))" } ?? "")
        if let over = d.weeklyOverBy {
            Caption("Over the weekly limit by \(Fmt.money(over))", color: Theme.critical)
        }
        if !d.isAvailable {
            Caption(unavailableText(d), color: Theme.critical)
        }
        if let end = d.endsAt {
            Caption(now >= end ? "Promotion ended \(Fmt.monthDay(end))" : "Promotion ends \(Fmt.monthDay(end))")
        }
    }

    private func unavailableText(_ d: DuetCredit) -> String {
        var text = "Duet credit is unavailable right now"
        if let r = d.lockedReason { text += " (\(r.replacingOccurrences(of: "_", with: " ")))" }
        if let again = d.availableAgainAt { text += ". Available again \(Fmt.weekdayTime(again))" }
        return text
    }
}

struct DailyCard: View {
    let duet: DuetCredit
    let meter: Meter
    let now: Date
    var amounts: AmountStyle = .left

    var body: some View {
        Card {
            SectionTitle(text: "24-hour limit", systemImage: "clock")
            if let amount = duet.dailyAmount(amounts), let limit = duet.dailyLimit {
                MoneyHeadline(amount: Fmt.money(amount), detail: "\(amounts.word) of \(Fmt.money(limit))", size: 22)
                if let f = duet.dailyFraction, let fill = duet.dailyFill(amounts) {
                    UsageBar(fraction: fill, level: meter.level(forPercentUsed: f * 100), height: 6, meaning: amounts.word)
                }
            }
            switch duet.dailyWindow(now: now) {
            case .running(let end):
                CaptionPair(leading: duet.dailyAmount(amounts.opposite).map { "\(Fmt.money($0)) \(amounts.opposite.word) in this window" } ?? "",
                            trailing: "Ends \(Fmt.countdown(to: end, now: now))")
            case .notStarted:
                Caption("Not started, begins at your next Duet use")
            case .resetting:
                Caption("This window has ended. Fresh numbers are on the way.")
            }
        }
    }
}

struct PlanCard: View {
    let snapshot: UsageSnapshot
    let now: Date
    var title = "Claude plan"

    var body: some View {
        Card {
            SectionTitle(text: title, systemImage: "gauge.with.dots.needle.33percent")
            if let w = snapshot.fiveHour {
                LimitRow(name: "5-hour session", window: w, meter: snapshot.meter,
                         reset: w.resetsAt.map { "Resets \(Fmt.countdown(to: $0, now: now))" })
            }
            if let w = snapshot.sevenDay {
                LimitRow(name: "Weekly", window: w, meter: snapshot.meter,
                         reset: w.resetsAt.map { "Resets \(Fmt.weekdayTime($0)) · \(Fmt.countdown(to: $0, now: now))" })
            }
            ForEach(snapshot.scoped) { s in
                LimitRow(name: "\(s.name) weekly", window: s.window, meter: snapshot.meter, reset: nil)
            }
            if !snapshot.hasPlanLimits {
                Caption("Couldn't read the 5-hour and weekly limits")
            }
        }
    }
}

struct LimitRow: View {
    let name: String
    let window: LimitWindow
    let meter: Meter
    let reset: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.callout)
                Spacer(minLength: 8)
                Text(window.displayPercent.map(Fmt.percent) ?? "—")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            UsageBar(fraction: (window.displayPercent ?? 0) / 100,
                     level: meter.level(forPercentUsed: window.displayPercent), height: 5)
            if let reset { Caption(reset) }
        }
    }
}

struct BreakdownCard: View {
    let snapshot: UsageSnapshot
    /// Leaves out Claude Duet for an account that has never had it.
    var showDuet = true

    var body: some View {
        Card {
            SectionTitle(text: "This week by product", systemImage: "chart.bar.xaxis")
            switch snapshot.breakdownStatus {
            case .current(let b):
                StackedBar(rows: shown(b.rows))
                Legend(rows: shown(b.rows))
            case .previousWeek(let b):
                Text("No usage yet this week").font(.callout).foregroundStyle(.secondary)
                Caption("Last week: " + shown(b.rows).filter { ($0.percent ?? 0) >= 1 }.prefix(3)
                    .map { "\($0.displayName) \(Fmt.percent($0.percent ?? 0))" }.joined(separator: " · "))
            case .empty:
                Text("No usage yet this week").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func shown(_ rows: [BreakdownRow]) -> [BreakdownRow] {
        showDuet ? rows : rows.filter { $0.key != "claude_duet" }
    }
}

struct StackedBar: View {
    let rows: [BreakdownRow]

    var body: some View {
        let total = max(1, rows.reduce(0) { $0 + max(0, $1.percent ?? 0) })
        GeometryReader { geo in
            HStack(spacing: 1.5) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                    let share = max(0, row.percent ?? 0) / total
                    if share > 0 {
                        Rectangle()
                            .fill(Theme.productColor(row.key, index: i))
                            .frame(width: max(2, geo.size.width * share))
                    }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct Legend: View {
    let rows: [BreakdownRow]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                HStack(spacing: 5) {
                    Circle().fill(Theme.productColor(row.key, index: i)).frame(width: 7, height: 7)
                    Text(row.displayName).lineLimit(1)
                    Text(Fmt.percent(row.percent ?? 0)).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CreditsRow: View {
    let status: CreditsStatus

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch status {
            case .off:
                Image(systemName: "checkmark.shield.fill").foregroundStyle(Theme.good)
                Text("Usage credits: Off, you can't be charged extra").foregroundStyle(Theme.good)
            case .on:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.critical)
                Text("Usage credits: On. Claude can charge you for extra usage.").foregroundStyle(Theme.critical)
            case .unknown:
                Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
                Text("Usage credits: couldn't read the setting").foregroundStyle(.secondary)
            }
        }
        .font(.callout.weight(.medium))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 4)
    }
}

struct SignInCard: View {
    let commands: AppCommands

    var body: some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.exclamationmark")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sign in to Claude").font(.headline)
                    Caption("Kwotabar reads your usage from claude.ai. You sign in on Claude's own page, so your password never passes through this app.")
                }
            }
            Button {
                commands.openSignIn()
            } label: {
                Text("Sign in to Claude").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .controlSize(.large)
        }
    }
}

/// Offline, error and data-format messages above the numbers.
struct StatusBanners: View {
    @ObservedObject var controller: UsageController

    var body: some View {
        VStack(spacing: 6) {
            switch controller.status {
            case .offline:
                banner("wifi.slash", "Offline" + since, .secondary)
            case .failed(let message):
                banner("exclamationmark.arrow.circlepath", "\(message).\(retryText)" + since, Theme.amber)
            default:
                EmptyView()
            }
            if controller.status != .signedOut, controller.formatProblem {
                banner("questionmark.diamond", "Claude's data format changed. Some numbers are hidden rather than shown wrong.", Theme.amber)
            }
        }
    }

    private var since: String {
        guard let u = controller.lastUpdated else { return "" }
        return " Showing numbers from \(Fmt.time(u))."
    }

    private var retryText: String {
        guard let next = controller.nextRefreshAt else { return "" }
        return " Trying again \(Fmt.countdown(to: next, now: controller.now))."
    }

    private func banner(_ icon: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.12)))
    }
}
