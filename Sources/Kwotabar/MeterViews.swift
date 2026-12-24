import SwiftUI
import KwotabarCore

// The meters shared by the dropdown, the notch panel and the Settings preview.

extension Theme {
    /// The colour of a meter: Claude orange or ChatGPT black/white, amber or red when a limit is close.
    static func meterColor(_ service: Service, _ level: Meter.Level) -> Color {
        switch level {
        case .warning: return amber
        case .critical: return critical
        case .normal: return service == .claude ? claude : Color.primary
        }
    }

    /// Colour for a number: normal text unless a limit is close.
    static func textColor(_ level: Meter.Level) -> Color {
        switch level {
        case .warning: return amber
        case .critical: return critical
        case .normal: return Color.primary
        }
    }

}

/// The notch panel is pure black, where the usual macOS greys look washed out. It turns this on to
/// get brighter text and tracks.
private struct MeterOnBlackKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var meterOnBlack: Bool {
        get { self[MeterOnBlackKey.self] }
        set { self[MeterOnBlackKey.self] = newValue }
    }
}

/// What one meter area shows.
enum ServiceState: Equatable {
    case meters(MeterGroup)
    case signedOut
    case loading
    case message(String)
}

/// One area in the dropdown or the notch: Claude Duet, the Claude plan or Codex.
struct MeterRow: Identifiable, Equatable {
    let kind: MeterKind
    let state: ServiceState
    /// "Claude Max plan"
    var title: String
    var id: String { kind.rawValue }
}

@MainActor
enum MeterRows {
    /// The areas to show, in order: Duet (only with promotional credit), the Claude plan, Codex.
    /// Services turned off in Settings are left out. A signed-out or loading Claude shows one area.
    static func make(_ controller: UsageController, _ codex: CodexController, _ settings: AppSettings) -> [MeterRow] {
        var rows: [MeterRow] = []
        let set = settings.meterSet, style = settings.amountStyle
        let planTitle = MeterKind.planTitle(settings.claudePlan)
        if settings.claudeEnabled {
            if controller.status == .signedOut {
                rows.append(MeterRow(kind: .plan, state: .signedOut, title: "Claude"))
            } else if let s = controller.snapshot {
                let duet = controller.promotionOver ? nil : Meters.duet(s, set: set, style: style, now: controller.now)
                let plan = Meters.plan(s, plan: settings.claudePlan, set: set, style: style, now: controller.now)
                if let duet { rows.append(MeterRow(kind: .duet, state: .meters(duet), title: duet.title)) }
                if let plan { rows.append(MeterRow(kind: .plan, state: .meters(plan), title: plan.title)) }
                if duet == nil && plan == nil {
                    rows.append(MeterRow(kind: .plan, state: .message("Claude didn't send any limits"), title: planTitle))
                }
            } else {
                rows.append(MeterRow(kind: .plan, state: controller.status == .starting ? .loading : .message("No Claude numbers yet"),
                                     title: "Claude"))
            }
        }
        if settings.codexEnabled && codex.isShown {
            if codex.status == .signedOut {
                rows.append(MeterRow(kind: .codex, state: .signedOut, title: "Codex"))
            } else if let s = codex.snapshot {
                let group = Meters.codex(s, set: set, style: style, now: codex.now)
                rows.append(MeterRow(kind: .codex, state: group.items.isEmpty && group.lines.isEmpty
                                     ? .message("Codex didn't send any limits") : .meters(group), title: "Codex"))
            } else {
                rows.append(MeterRow(kind: .codex, state: codex.status == .starting ? .loading : .message("No Codex numbers yet"),
                                     title: "Codex"))
            }
        }
        return rows
    }
}

/// A round meter that fills clockwise from the top, with an optional "even pace" mark.
struct RingMeter<Center: View>: View {
    let fill: Double
    let color: Color
    var size: CGFloat = 52
    var lineWidth: CGFloat = 5
    /// Where an even pace would be (0…1), drawn as a short tick across the ring.
    var marker: Double? = nil
    @ViewBuilder var center: () -> Center
    @Environment(\.meterOnBlack) private var onBlack

    var body: some View {
        ZStack {
            Circle().stroke(onBlack ? Color.white.opacity(0.26) : Color.primary.opacity(0.14), lineWidth: lineWidth)
            if fill > 0 {
                Circle()
                    .trim(from: 0, to: min(1, max(0.002, fill)))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            if let marker {
                PaceMark(onBlack: onBlack, height: lineWidth + 5)
                    .offset(y: -(size - lineWidth) / 2 + lineWidth / 2)
                    .rotationEffect(.degrees(360 * min(1, max(0, marker))))
                    .accessibilityHidden(true)
            }
            center()
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}

/// The small "even pace" mark on a ring or bar. On black (the dropdown and the notch) it has a thin black edge,
/// so it still shows where it crosses a white meter (Codex's colour there).
private struct PaceMark: View {
    let onBlack: Bool
    let height: CGFloat

    var body: some View {
        Capsule()
            .fill(onBlack ? Color.white : Color.primary)
            .frame(width: 2, height: height)
            .padding(onBlack ? 1 : 0)
            .background(Capsule().fill(Color.black.opacity(onBlack ? 1 : 0)))
    }
}

/// A slim straight meter, with an optional "even pace" mark.
struct LineMeter: View {
    let fill: Double
    let color: Color
    var height: CGFloat = 6
    var marker: Double? = nil
    @Environment(\.meterOnBlack) private var onBlack

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(onBlack ? Color.white.opacity(0.26) : Color.primary.opacity(0.14))
                if fill > 0 {
                    Capsule().fill(color)
                        .frame(width: max(height, geo.size.width * min(1, max(0, fill))))
                }
                if let marker {
                    PaceMark(onBlack: onBlack, height: height + 6)
                        .offset(x: geo.size.width * min(1, max(0, marker)) - (onBlack ? 2 : 1))
                        .accessibilityHidden(true)
                }
            }
            .frame(height: geo.size.height)
        }
        .frame(height: height)
    }
}

/// One meter area, as a row (dropdown) or a column (notch), in ring or bar style.
struct MeterArea: View {
    enum Layout { case row, column }

    let row: MeterRow
    let style: MeterStyle
    let set: MeterSet
    var layout: Layout = .row
    /// Opens the full details for this service.
    var onOpen: () -> Void = {}
    /// "Sign in" (Claude) or "Open ChatGPT" (Codex) when signed out.
    var onSignIn: () -> Void = {}

    static let ringCellWidth: CGFloat = 76

    @State private var explaining = false
    @Environment(\.meterOnBlack) private var onBlack
    /// Labels such as "used of $500".
    private var labelStyle: AnyShapeStyle { onBlack ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.secondary) }
    /// Reset times.
    private var faintStyle: AnyShapeStyle { onBlack ? AnyShapeStyle(Color.white.opacity(0.62)) : AnyShapeStyle(.tertiary) }
    /// The big numbers, and the Codex meter, which is white on black.
    private func valueColor(_ level: Meter.Level) -> Color { onBlack && level == .normal ? .white : Theme.textColor(level) }
    private func barColor(_ level: Meter.Level) -> Color {
        onBlack && level == .normal && service == .codex ? .white : Theme.meterColor(service, level)
    }

    private var kind: MeterKind { row.kind }
    private var service: Service { kind.service }
    private var serviceName: String { service == .claude ? "Claude" : "Codex" }

    var body: some View {
        switch row.state {
        case .meters(let group):
            meters(group)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
                .help("Show \(serviceName) details")
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: "Show details", onOpen)
        case .signedOut:
            stateView {
                VStack(alignment: layout == .column ? .center : .leading, spacing: 1) {
                    Text("Signed out of \(serviceName)").font(.callout.weight(.semibold))
                    Text(service == .claude ? "Sign in to see your usage" : "Sign in to Codex to see your limits")
                        .font(.caption).foregroundStyle(labelStyle)
                }
                Button(service == .claude ? "Sign in" : "Open ChatGPT", action: onSignIn).controlSize(.small)
            }
        case .loading:
            stateView {
                ProgressView().controlSize(.small)
                Text("Loading \(serviceName) usage…").font(.callout).foregroundStyle(labelStyle)
            }
        case .message(let text):
            stateView {
                Text(text).font(.callout).foregroundStyle(labelStyle)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
        }
    }

    @ViewBuilder
    private func stateView<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        if layout == .column {
            VStack(spacing: 6) {
                AppIcon(service: service, size: 26)
                content()
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: 10) {
                AppIcon(service: service, size: 22)
                content()
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Meters

    @ViewBuilder
    private func meters(_ group: MeterGroup) -> some View {
        switch (set, style, layout) {
        case (.main, .ring, .row):
            if let item = group.items.first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .top, spacing: 12) {
                        ring(item, group: group, size: 52, lineWidth: 5)
                        VStack(alignment: .leading, spacing: 1) {
                            titleLine(group, font: .caption)
                            valueLine(item, size: 20)
                            if let note = item.note { Text(note).font(.caption).foregroundStyle(labelStyle).lineLimit(1) }
                            paceLine(item).padding(.top, 2)
                        }
                        Spacer(minLength: 0)
                    }
                    linesView(group.lines, miniBars: true).padding(.leading, 64)
                }
            } else { headerAndLines(group) }
        case (.main, .bar, .row):
            if let item = group.items.first {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        AppIcon(service: service, size: 15).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 3 }
                        titleLine(group, font: .callout)
                        Spacer(minLength: 4)
                        valueLine(item, size: 17)
                    }
                    .lineLimit(1)
                    LineMeter(fill: item.fill, color: barColor(item.level), height: 7, marker: item.marker)
                    if let note = item.note { Text(note).font(.caption).foregroundStyle(labelStyle) }
                    paceLine(item)
                    linesView(group.lines, miniBars: true)
                }
            } else { headerAndLines(group) }
        case (.main, .ring, .column):
            if let item = group.items.first {
                VStack(spacing: 2) {
                    ring(item, group: group, size: 56, lineWidth: 5)
                    Text(item.value).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(valueColor(item.level)).padding(.top, 5)
                    Text(columnLabel(item)).font(.caption).foregroundStyle(labelStyle)
                    if let note = item.note { Text(note).font(.system(size: 11)).foregroundStyle(faintStyle) }
                    paceLine(item, centered: true).padding(.top, 3)
                    linesView(group.lines, miniBars: false, centered: true).padding(.top, 3)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            } else { headerAndLines(group) }
        case (.main, .bar, .column):
            if let item = group.items.first {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        AppIcon(service: service, size: 14)
                        Text(group.title).font(.caption).foregroundStyle(labelStyle).lineLimit(1)
                    }
                    Text(item.value).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(valueColor(item.level)).padding(.top, 4).padding(.bottom, 6)
                    LineMeter(fill: item.fill, color: barColor(item.level), height: 6, marker: item.marker)
                    Text(item.detail).font(.caption).foregroundStyle(labelStyle).padding(.top, 6)
                    if let note = item.note { Text(note).font(.system(size: 11)).foregroundStyle(faintStyle) }
                    paceLine(item).padding(.top, 4)
                    linesView(group.lines, miniBars: false).padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else { headerAndLines(group) }
        case (.all, .ring, _):
            VStack(alignment: .leading, spacing: 7) {
                header(group)
                HStack(alignment: .top, spacing: 0) {
                    ForEach(group.items) { smallRing($0) }
                }
                linesView(group.lines, miniBars: false)
            }
        case (.all, .bar, _):
            VStack(alignment: .leading, spacing: 7) {
                header(group)
                ForEach(group.items) { barRow($0) }
                linesView(group.lines, miniBars: false)
            }
        }
    }

    /// The meter's name, with a small question mark that explains its limits (dropdown only).
    private func titleLine(_ group: MeterGroup, font: Font) -> some View {
        HStack(spacing: 4) {
            Text(group.title).font(font).foregroundStyle(labelStyle)
            if layout == .row { explainButton(group) }
        }
    }

    private func explainButton(_ group: MeterGroup) -> some View {
        Button { explaining = true } label: {
            Image(systemName: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("What do these limits mean?")
        .accessibilityLabel("Explain \(group.title) limits")
        .popover(isPresented: $explaining, arrowEdge: .trailing) {
            LimitsExplainedView(kind: kind, title: group.title)
        }
    }

    private func header(_ group: MeterGroup) -> some View {
        HStack(spacing: 6) {
            AppIcon(service: service, size: 15)
            Text(group.title).font(.callout.weight(.semibold)).foregroundStyle(labelStyle)
            if layout == .row { explainButton(group) }
        }
    }

    private func headerAndLines(_ group: MeterGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header(group)
            linesView(group.lines, miniBars: false)
        }
    }

    /// What sits in the middle of a ring: "$" for Duet, the plan's name ("Max", "Pro"), the ChatGPT logo for Codex.
    @ViewBuilder
    private func ringCenter(_ group: MeterGroup, size: CGFloat) -> some View {
        switch kind {
        case .duet:
            Text("$").font(.system(size: size * 0.3, weight: .semibold, design: .rounded)).foregroundStyle(Theme.claude)
        case .plan:
            Text(group.center)
                .font(.system(size: size * (group.center.count > 4 ? 0.17 : 0.22), weight: .semibold, design: .rounded))
                .minimumScaleFactor(0.6).lineLimit(1).padding(.horizontal, 6)
                .foregroundStyle(Theme.claude)
        case .codex:
            LogoMark(service: .codex, size: size * 0.36, color: onBlack ? .white : nil)
        }
    }

    private func ring(_ item: MeterItem, group: MeterGroup, size: CGFloat, lineWidth: CGFloat) -> some View {
        RingMeter(fill: item.fill, color: barColor(item.level), size: size, lineWidth: lineWidth, marker: item.marker) {
            ringCenter(group, size: size)
        }
    }

    private func valueLine(_ item: MeterItem, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(item.value).font(.system(size: size, weight: .semibold)).monospacedDigit()
                .foregroundStyle(valueColor(item.level))
            Text(item.detail).font(.caption).foregroundStyle(labelStyle)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    /// "On track. Plenty left for the week." in green, or "Ahead of pace. At this rate…" in amber.
    @ViewBuilder
    private func paceLine(_ item: MeterItem, centered: Bool = false) -> some View {
        if let text = item.paceText, let pace = item.pace {
            let (icon, color): (String, AnyShapeStyle) = {
                switch pace.status {
                case .plenty, .onTrack: return ("checkmark.circle", AnyShapeStyle(Theme.good))
                case .runsOut: return ("chart.line.uptrend.xyaxis", AnyShapeStyle(Theme.amber))
                default: return ("arrow.up.right.circle", labelStyle)
                }
            }()
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: icon).font(.caption)
                Text(text).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(color)
            .multilineTextAlignment(centered ? .center : .leading)
            .frame(maxWidth: layout == .column && style == .ring ? 190 : nil)
        }
    }

    /// "Duet used of $500", "Max weekly used", "Codex weekly used"
    private func columnLabel(_ item: MeterItem) -> String {
        kind == .duet ? "Duet \(item.detail)" : "\(kind == .plan ? groupCenter : kind.shortName) \(item.title.lowercased()) \(item.word)"
    }

    private var groupCenter: String {
        if case .meters(let g) = row.state { return g.center }
        return kind.shortName
    }

    private func smallRing(_ item: MeterItem) -> some View {
        VStack(spacing: 3) {
            RingMeter(fill: item.fill, color: barColor(item.level), size: 42, lineWidth: 4.5, marker: item.marker) { EmptyView() }
            Text(item.value).font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(valueColor(item.level))
                .lineLimit(1).minimumScaleFactor(0.75)
            Text("\(item.title) \(item.word)").font(.system(size: 10)).foregroundStyle(labelStyle)
                .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if let note = item.note {
                Text(note).font(.system(size: 10)).foregroundStyle(labelStyle)
                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(width: Self.ringCellWidth)
    }

    private func barRow(_ item: MeterItem) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(item.title).font(.callout)
                Spacer(minLength: 4)
                Text(item.value).font(.callout.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(valueColor(item.level))
                Text(item.detail).font(.caption).foregroundStyle(labelStyle)
            }
            .lineLimit(1)
            LineMeter(fill: item.fill, color: barColor(item.level), height: 5, marker: item.marker)
            if let note = item.note { Text(note).font(.caption2).foregroundStyle(labelStyle) }
        }
    }

    @ViewBuilder
    private func linesView(_ lines: [MeterLine], miniBars: Bool, centered: Bool = false) -> some View {
        if !lines.isEmpty {
            VStack(alignment: centered ? .center : .leading, spacing: 3) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in lineView(line, miniBar: miniBars) }
            }
        }
    }

    private func lineView(_ line: MeterLine, miniBar: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if line.level != .normal {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(line.level == .critical ? Theme.critical : Theme.amber)
            } else if miniBar, let fill = line.fill {
                LineMeter(fill: fill, color: barColor(.normal), height: 5)
                    .frame(width: 34)
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
            }
            Text(line.text).font(.caption).foregroundStyle(onBlack ? Color.white : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What each limit means, in everyday words. Opened from the small question mark next to a meter's name.
struct LimitsExplainedView: View {
    let kind: MeterKind
    /// "Claude Max plan"
    let title: String

    static func entries(_ kind: MeterKind) -> [(String, String)] {
        switch kind {
        case .duet:
            return [
                ("Weekly credit", "Promotional credit Claude added to your account: a dollar amount you can use each week. It starts fresh at the reset time shown."),
                ("24-hour limit", "A smaller daily cap inside the weekly credit. It starts with your first use and resets 24 hours later."),
                ("When it ends", "When the promotion ends, this meter goes away by itself."),
            ]
        case .plan:
            return [
                ("Weekly limit", "How much you can use Claude over 7 days. It starts fresh at the reset time shown."),
                ("5-hour session", "A shorter limit that starts with your first message and resets 5 hours later, so a busy afternoon can't use up your whole week."),
                ("Model limits", "Some models have their own weekly limit as well. They show under All limits, or as a warning when one gets close."),
                ("Usage credits", "If you turn them on at claude.ai, Claude keeps working after you hit a limit and charges you for the extra. Kwotabar warns you in red when they're on."),
            ]
        case .codex:
            return [
                ("Weekly limit", "How much you can use Codex over 7 days, as part of your ChatGPT plan. It starts fresh at the reset time shown."),
                ("5-hour limit", "A shorter limit that resets 5 hours after it starts."),
                ("Free resets", "OpenAI sometimes gives you a free limit reset. Kwotabar only shows it; you decide whether to use it in Codex."),
            ]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(title) limits, explained", systemImage: "questionmark.circle").font(.headline)
            ForEach(Self.entries(kind), id: \.0) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.0).font(.callout.weight(.semibold))
                    Text(entry.1).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Divider()
            HStack(alignment: .top, spacing: 8) {
                Capsule().fill(Color.primary).frame(width: 2, height: 12).padding(.top, 2)
                Text("The small mark on each meter is where you'd be if you spread your use evenly. Past the mark means you're using it faster than that.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

/// All the meter areas, stacked, as the dropdown and the Settings preview show them.
struct MetersContent: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    let commands: AppCommands

    var body: some View {
        let rows = MeterRows.make(controller, codex, settings)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Divider() }
                MeterArea(row: row, style: settings.meterStyle, set: settings.meterSet, layout: .row,
                          onOpen: { commands.openDetails(row.kind.service) },
                          onSignIn: { row.kind.service == .claude ? commands.openSignIn() : commands.openChatGPT() })
            }
        }
    }
}

/// Where one icon and its number sit in the menu bar, and what its hover tip says.
struct MenuBarTipArea: Equatable, Sendable {
    let rect: CGRect
    let tip: String
}

private struct MenuBarTipKey: PreferenceKey {
    static let defaultValue: [MenuBarTipArea] = []
    static func reduce(value: inout [MenuBarTipArea], nextValue: () -> [MenuBarTipArea]) { value += nextValue() }
}

/// Kwotabar's K mark (as in the app icon, see Tools/make-icon.swift) for the menu bar. The K is black or
/// white to suit the menu bar, with its green leg. All of it turns amber, then red, as a limit gets close.
struct MenuBarK: View {
    let level: Meter.Level

    var body: some View {
        let s: CGFloat = 15.0 / 68   // the mark is 46 by 68 on the design's 110-point square
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: (x - 34) * s, y: (y - 21) * s) }
        let stroke = StrokeStyle(lineWidth: 12 * s, lineCap: .round)
        return ZStack {
            Path { path in
                path.move(to: p(40, 27)); path.addLine(to: p(40, 83))
                path.move(to: p(44, 58)); path.addLine(to: p(72, 27))
            }
            .stroke(Theme.textColor(level), style: stroke)
            Path { path in
                path.move(to: p(51, 53)); path.addLine(to: p(74, 83))
            }
            .stroke(level == .normal ? Theme.accent : Theme.textColor(level), style: stroke)
        }
        .frame(width: 46 * s, height: 68 * s)
        .frame(width: 18, height: 18)
    }
}

/// The icons and numbers shown in the menu bar itself.
struct MenuBarLabel: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    /// Told where each icon and number is, so each gets its own hover tip.
    var tips: MenuBarTips? = nil
    /// Draws this style instead of the chosen one, with sample numbers until there are real ones (welcome screen).
    var example: MenuBarStyle? = nil

    /// One number in the menu bar; `tip` names it in the hover tip and for VoiceOver.
    struct Part: Equatable {
        let text: String
        let level: Meter.Level
        var tip: String? = nil
    }

    var body: some View {
        Group {
            if iconOnly {
                MenuBarK(level: level).background(tipArea(tip))
            } else {
                numbers
            }
        }
        .padding(.horizontal, 5)
        .onPreferenceChange(MenuBarTipKey.self) { areas in
            MainActor.assumeIsolated { tips?.update(areas) }
        }
    }

    private var iconOnly: Bool { (example ?? settings.menuBarStyle) == .icon }

    /// The most urgent level among the limits, which colours the K icon.
    private var level: Meter.Level {
        let levels = (claudeParts + [codexPart].compactMap { $0 }).map(\.level)
        return levels.contains(.critical) ? .critical : levels.contains(.warning) ? .warning : .normal
    }

    @ViewBuilder
    private var numbers: some View {
        let claude = claudeParts
        let codexPart = self.codexPart
        HStack(spacing: 5) {
            // Every number has its own icon in front, so the plan's number isn't mistaken for part of Duet.
            if claude.isEmpty && codexPart == nil {
                AppIcon(service: settings.claudeEnabled || !settings.codexEnabled ? .claude : .codex, size: 16)
            }
            ForEach(Array(claude.enumerated()), id: \.offset) { index, part in
                HStack(spacing: 5) {
                    AppIcon(service: .claude, size: 16).padding(.leading, index > 0 ? 7 : 0)
                    Text(part.text).foregroundStyle(Theme.textColor(part.level))
                }
                .background(tipArea(part.tip))
            }
            if let codexPart {
                HStack(spacing: 5) {
                    AppIcon(service: .codex, size: 16).padding(.leading, claude.isEmpty ? 0 : 7)
                    Text(codexPart.text).foregroundStyle(Theme.textColor(codexPart.level))
                }
                .background(tipArea(codexPart.tip))
            }
        }
        .font(.system(size: NSFont.menuBarFont(ofSize: 0).pointSize).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
    }

    /// Reports where an icon and its number are (in the menu bar item), with its hover tip.
    private func tipArea(_ tip: String?) -> some View {
        GeometryReader { g in
            Color.clear.preference(key: MenuBarTipKey.self,
                                   value: tip.map { [MenuBarTipArea(rect: g.frame(in: .global), tip: $0)] } ?? [])
        }
    }

    // The icon stands for every limit, whichever numbers are turned on for "Icons and numbers".
    private var wantsDuet: Bool { iconOnly || settings.menuShowDuet }
    private var wantsPlan: Bool { iconOnly || settings.menuShowPlan }
    private var wantsCodex: Bool { iconOnly || settings.menuShowCodex }

    private var showsDuet: Bool { wantsDuet && !controller.promotionOver && controller.snapshot?.duet != nil }

    /// Duet dollars and the plan's weekly percent, whichever are turned on in Settings.
    var claudeParts: [Part] {
        guard settings.claudeEnabled, wantsDuet || wantsPlan else { return [] }
        if example != nil, controller.status == .signedOut || controller.snapshot == nil { return [Part(text: "62%", level: .normal)] }
        if controller.status == .signedOut { return [Part(text: "Sign in", level: .normal, tip: "Claude: not signed in")] }
        guard let s = controller.snapshot else { return [Part(text: "—", level: .normal, tip: "Claude: no numbers yet")] }
        let style = settings.amountStyle, now = controller.now
        var parts: [Part] = []
        if showsDuet, let g = Meters.duet(s, set: .main, style: style, now: now), let item = g.items.first {
            parts.append(Part(text: item.value, level: g.level, tip: "Claude Duet: \(item.value) \(item.detail)"))
        }
        if wantsPlan, let g = Meters.plan(s, set: .main, style: style, now: now), let item = g.items.first {
            parts.append(Part(text: item.value, level: g.level,
                              tip: "\(MeterKind.planTitle(settings.claudePlan)): \(item.value) \(item.detail)"))
        }
        return parts.isEmpty ? [Part(text: "—", level: .normal, tip: "Claude: no numbers yet")] : parts
    }

    var codexPart: Part? {
        guard wantsCodex, settings.codexEnabled else { return nil }
        if example != nil, codex.status == .signedOut || codex.snapshot == nil { return Part(text: "76%", level: .normal) }
        guard codex.isShown else { return nil }
        if codex.status == .signedOut { return Part(text: "Sign in", level: .normal, tip: "Codex: not signed in") }
        guard let s = codex.snapshot else { return Part(text: "—", level: .normal, tip: "Codex: no numbers yet") }
        let g = Meters.codex(s, set: .main, style: settings.amountStyle, now: codex.now)
        guard let item = g.items.first else { return Part(text: "—", level: g.level, tip: "Codex: no numbers yet") }
        return Part(text: item.value, level: g.level, tip: "Codex: \(item.value) \(item.detail)")
    }

    /// Every number named, one per line: "Claude Duet: $7.44 used of $500", "Claude Max plan: 6% used of weekly",
    /// "Codex: 1% used of weekly". (Each icon's own hover tip shows its line.)
    var tip: String {
        let lines = (claudeParts + [codexPart].compactMap { $0 }).compactMap(\.tip)
        return lines.isEmpty ? "Kwotabar" : lines.joined(separator: "\n")
    }

    /// What VoiceOver reads for the menu bar item: the same names as the hover tip.
    var spoken: String {
        "Kwotabar. " + tip.replacingOccurrences(of: "\n", with: ", ")
    }
}
