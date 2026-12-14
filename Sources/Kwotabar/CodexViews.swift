import SwiftUI
import KwotabarCore

// Codex sections, shown in the Codex popover and the dashboard.

enum CodexText {
    static func reset(_ w: CodexWindow, now: Date) -> String? {
        guard let r = w.resetsAt else { return nil }
        if w.kind == .fiveHour { return "Resets \(Fmt.countdown(to: r, now: now))" }
        return "Resets \(Fmt.weekdayTime(r)) · \(Fmt.countdown(to: r, now: now))"
    }

    static func credits(_ c: CodexCredits) -> String {
        if c.unlimited == true { return "Unlimited" }
        if c.hasCredits == false, (c.balance ?? 0) < 0.005 { return "None" }
        if let b = c.balance { return "\(Fmt.number(b)) left" }
        return c.hasCredits == false ? "None" : "—"
    }
}

struct CodexCard: View {
    let codex: CodexSnapshot
    let now: Date
    var amounts: AmountStyle = .left
    /// "Codex" on the dashboard; "Usage limits" in the Codex popover, whose header already says Codex.
    var title = "Codex"
    private let meter = Meter()

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(text: title, systemImage: title == "Codex" ? "chevron.left.forwardslash.chevron.right" : "gauge.with.dots.needle.33percent")
                Spacer()
                if let plan = codex.planName {
                    Text(plan).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            let windows = codex.windows
            if let first = windows.first {
                headline(first)
                ForEach(Array(windows.dropFirst().enumerated()), id: \.offset) { _, w in
                    CodexLimitRow(name: "\(w.name) limit", window: w, amounts: amounts, reset: CodexText.reset(w, now: now))
                }
            } else {
                Text("Codex didn't report any limits").font(.callout).foregroundStyle(.secondary)
            }
            if codex.limitReached {
                Caption("Codex usage limit reached", color: Theme.critical)
            }
            if codex.usageAllowed == false {
                Caption("Codex says ordinary use isn't available right now", color: Theme.critical)
            }
            ForEach(codex.others) { limit in
                ForEach(Array(limit.windows.enumerated()), id: \.offset) { _, w in
                    CodexLimitRow(name: "\(limit.displayName), \(w.name.lowercased())", window: w, amounts: amounts, reset: nil)
                }
            }
            if let c = codex.credits {
                HStack(alignment: .firstTextBaseline) {
                    Text("Credits").font(.callout)
                    Spacer()
                    Text(CodexText.credits(c)).font(.callout.weight(.semibold)).monospacedDigit()
                }
            }
            if codex.freeResetCount > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.counterclockwise.circle").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(codex.freeResetCount == 1 ? "1 free limit reset available" : "\(codex.freeResetCount) free limit resets available")
                            .font(.callout)
                        Caption(resetNote)
                    }
                }
            }
        }
    }

    private var resetNote: String {
        var parts: [String] = []
        if let e = codex.nextFreeResetExpiry { parts.append("Expires \(Fmt.monthDay(e))") }
        parts.append("Use it in Codex if you need it. Kwotabar never uses it.")
        return parts.joined(separator: ". ")
    }

    @ViewBuilder
    private func headline(_ w: CodexWindow) -> some View {
        MoneyHeadline(amount: Fmt.percent(w.percent(amounts)), detail: "\(amounts.word) of \(w.name.lowercased()) limit")
        UsageBar(fraction: w.fill(amounts), level: meter.level(forPercentUsed: w.used), service: .codex, meaning: amounts.word)
        CaptionPair(leading: "\(Fmt.percent(w.percent(amounts.opposite))) \(amounts.opposite.word)",
                    trailing: CodexText.reset(w, now: now) ?? "")
    }
}

struct CodexLimitRow: View {
    let name: String
    let window: CodexWindow
    let amounts: AmountStyle
    let reset: String?
    private let meter = Meter()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.callout).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(Fmt.percent(window.percent(amounts))) \(amounts.word)")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
            }
            UsageBar(fraction: window.fill(amounts), level: meter.level(forPercentUsed: window.used), service: .codex, height: 5,
                     meaning: amounts.word)
            if let reset { Caption(reset) }
        }
    }
}

/// What to show when there are no Codex numbers: not installed, signed out or still loading.
struct CodexStateCard: View {
    @ObservedObject var codex: CodexController
    let commands: AppCommands

    var body: some View {
        switch codex.status {
        case .signedOut:
            Card {
                HStack(spacing: 10) {
                    Image(systemName: "person.crop.circle.badge.exclamationmark")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sign in to Codex").font(.headline)
                        Caption("Sign in to Codex in the ChatGPT app or the Codex tool. Kwotabar picks up your limits from there by itself, and never sees your login.")
                    }
                }
                Button {
                    commands.openChatGPT()
                } label: {
                    Text("Open ChatGPT").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
            }
        case .notInstalled:
            Card {
                SectionTitle(text: "Codex", systemImage: "chevron.left.forwardslash.chevron.right")
                Text("Codex wasn't found on this Mac").font(.callout.weight(.medium))
                Caption("Kwotabar reads Codex limits from the ChatGPT app or the Codex tool. Install either one and sign in to Codex, and Codex will show up here.")
            }
        case .cantRun:
            Card {
                SectionTitle(text: "Codex", systemImage: "chevron.left.forwardslash.chevron.right")
                Text("This Codex can't run on this Mac").font(.callout.weight(.medium))
                Caption(CodexController.cantRunMessage)
            }
        case .off:
            Card {
                SectionTitle(text: "Codex", systemImage: "chevron.left.forwardslash.chevron.right")
                Caption("Codex is turned off in Settings.")
            }
        default:
            HStack(spacing: 8) {
                if codex.status == .starting || codex.isRefreshing { ProgressView().controlSize(.small) }
                Text(codex.status == .starting || codex.isRefreshing ? "Asking Codex for your limits…" : "No Codex numbers yet.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
        }
    }
}

/// Offline and error messages above the Codex numbers.
struct CodexBanners: View {
    @ObservedObject var codex: CodexController

    var body: some View {
        switch codex.status {
        case .offline:
            banner("wifi.slash", "Offline" + since, .secondary)
        case .failed(let message):
            banner("exclamationmark.arrow.circlepath", "\(message).\(retryText)" + since, Theme.amber)
        default:
            EmptyView()
        }
    }

    private var since: String {
        guard let u = codex.lastUpdated, codex.snapshot != nil else { return "" }
        return " Showing numbers from \(Fmt.time(u))."
    }

    private var retryText: String {
        guard let next = codex.nextRefreshAt else { return "" }
        return " Trying again \(Fmt.countdown(to: next, now: codex.now))."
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

/// The Codex card, or the right message when there are no numbers.
struct CodexSection: View {
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    let commands: AppCommands
    var title = "Codex"

    var body: some View {
        if let s = codex.snapshot, codex.status != .signedOut {
            CodexCard(codex: s, now: codex.now, amounts: settings.amountStyle, title: title)
        } else {
            CodexStateCard(codex: codex, commands: commands)
        }
    }
}
