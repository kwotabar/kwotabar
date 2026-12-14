import SwiftUI
import KwotabarCore

extension View {
    /// The dropdown's look: black like the notch panel, with bright text, in light and dark mode alike.
    /// Used by the dropdown itself and by its previews in Settings and the welcome screen, so they always match.
    func dropdownLook(cornerRadius: CGFloat) -> some View {
        environment(\.meterOnBlack, true)
            .environment(\.colorScheme, .dark)
            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.black))
    }
}

/// What the dropdown keeps while it's open: the one-time "Kwotabar lives here" line (after the
/// welcome screen), and which status banners have been opened. Both reset when it closes.
final class PopoverState: ObservableObject {
    @Published var showHint = false
    @Published var openStatus: Set<Service> = []

    /// How long the banner takes to open or close. PopoverHost moves the dropdown's edge with it.
    static let resizeDuration = 0.25
    /// SwiftUI's ease-in-out, spelled out so PopoverHost can follow exactly the same curve.
    static let resizeAnimation = Animation.timingCurve(0.42, 0, 0.58, 1, duration: resizeDuration)
    /// Told just before a change that animates the dropdown's height.
    var willResize: (() -> Void)?

    /// Opens or closes a status banner's details.
    /// With Reduce Motion on (Accessibility settings), the details open at once instead.
    func toggleStatus(_ service: Service) {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !still { willResize?() }
        withAnimation(still ? nil : Self.resizeAnimation) {
            if openStatus.contains(service) { openStatus.remove(service) } else { openStatus.insert(service) }
        }
    }
}

/// The small dropdown that opens from the menu bar: just the meters, with Details and Settings below.
struct PopoverView: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    @ObservedObject var status: StatusChecker
    @ObservedObject var updates: UpdateChecker
    let commands: AppCommands
    @ObservedObject var state = PopoverState()

    static let width: CGFloat = 340

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if state.showHint { menuBarHint }
            banners
            MetersContent(controller: controller, codex: codex, settings: settings, commands: commands)
            Divider()
            footer
        }
        .padding(14)
        .frame(width: Self.width)
        // Always laid out at full height and pinned to the top, so nothing is squeezed or drifts
        // inside the dropdown while its edge moves (see PopoverHost).
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxHeight: .infinity, alignment: .top)
        .tint(Theme.accent)
        .environment(\.meterOnBlack, true)
        .environment(\.colorScheme, .dark)
        .background(Color.black)
    }

    /// Points up at the menu bar icon, the first time the dropdown opens.
    private var menuBarHint: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrow.up").font(.callout.weight(.semibold)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Kwotabar lives here, in your menu bar").font(.callout.weight(.semibold))
                Text("Click its icon any time to see your limits.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent.opacity(0.16)))
    }

    @ViewBuilder
    private var banners: some View {
        let showClaude = settings.claudeEnabled
            && (controller.status.isProblem || (controller.status != .signedOut && controller.formatProblem))
        let showCodex = settings.codexEnabled && codex.isShown && codex.status.isProblem
        let outages = [Service.claude, .codex].filter { status.reports[$0]?.isProblem == true }
        let update = updates.updateAvailable
        if showClaude || showCodex || !outages.isEmpty || update != nil {
            VStack(spacing: 6) {
                ForEach(outages, id: \.self) { outageBanner($0) }
                if showClaude { StatusBanners(controller: controller) }
                if showCodex { CodexBanners(codex: codex) }
                if let update { updateBanner(update.version, update.page) }
            }
        }
    }

    /// "OpenAI is having problems right now ⌄": click to see what's wrong, without leaving the dropdown.
    private func outageBanner(_ service: Service) -> some View {
        let page = StatusChecker.pages[service]
        let report = status.reports[service]
        let color = report?.isOutage == true ? Theme.critical : Theme.amber
        let open = state.openStatus.contains(service)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                state.toggleStatus(service)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.icloud").foregroundStyle(color)
                    Text("\(page?.company ?? "") is having problems right now")
                        .font(.caption).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold)).foregroundStyle(color)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open ? "Hide the details" : "Show what's wrong")
            .accessibilityHint(open ? "Hides the details" : "Shows what's wrong")
            if open, let report {
                StatusDetails(report: report, page: page?.page, color: color, now: Date())
                    .padding(.top, 8)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color.opacity(0.12)))
        // The details open and close inside the box, never spilling over the meters below.
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func updateBanner(_ version: String, _ page: URL) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "arrow.down.circle").foregroundStyle(Theme.accent)
            Text("Kwotabar \(version) is available").font(.caption)
            Spacer(minLength: 0)
            Button("Download") { NSWorkspace.shared.open(page) }.buttonStyle(.link).font(.caption)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.accent.opacity(0.1)))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(updatedText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if refreshing {
                ProgressView().controlSize(.mini)
            } else {
                Button {
                    commands.refreshNow()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(controller.canRefreshNow ? "Refresh now" : "Kwotabar refreshes at most once a minute")
                .accessibilityLabel("Refresh")
            }
            Spacer()
            Button("Details") { commands.openDetails(nil) }
                .controlSize(.small)
                .help("Open the full details and history window")
            Button {
                commands.openSettings()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 14))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Settings")
            .accessibilityLabel("Settings")
        }
    }

    private var refreshing: Bool { (settings.claudeEnabled && controller.isRefreshing) || (codex.isShown && codex.isRefreshing) }

    private var updatedText: String {
        // The older of the two, so the time never looks fresher than it is.
        let dates = [settings.claudeEnabled ? controller.lastUpdated : nil, codex.isShown ? codex.lastUpdated : nil].compactMap { $0 }
        guard let oldest = dates.min() else { return "Not updated yet" }
        return "Updated \(Fmt.ago(oldest, now: controller.now))"
    }
}

extension UsageController.Status {
    var isProblem: Bool {
        switch self {
        case .offline, .failed: return true
        default: return false
        }
    }
}

extension CodexController.Status {
    var isProblem: Bool {
        switch self {
        case .offline, .failed: return true
        default: return false
        }
    }
}

/// Inside an opened status banner: each problem still going on (its stage, when it started, the
/// latest update from the company's team), what's affected, and a link to the full status page.
private struct StatusDetails: View {
    let report: StatusSummary
    let page: URL?
    let color: Color
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Rectangle().fill(color.opacity(0.3)).frame(height: 0.5)
            if report.incidents.isEmpty {
                Text("The status page says: \(report.description).")
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(report.incidents.prefix(3)) { incident in
                VStack(alignment: .leading, spacing: 4) {
                    Text(incident.name).font(.caption.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Text(incident.stage)
                            .font(.caption2.weight(.semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(color))
                        Text(times(incident)).font(.caption2).foregroundStyle(.secondary)
                    }
                    if let latest = incident.latest {
                        Text("\u{201C}\(latest)\u{201D}")
                            .font(.caption).foregroundStyle(.primary.opacity(0.9))
                            .lineLimit(6).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if report.incidents.count > 3 {
                Text("And \(report.incidents.count - 3) more on the status page.").font(.caption2).foregroundStyle(.secondary)
            }
            if !report.affected.isEmpty {
                Text("Affected: " + affected).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let page {
                Button("Full status page \u{2197}") { NSWorkspace.shared.open(page) }
                    .buttonStyle(.link).font(.caption2)
            }
        }
    }

    /// "Started 1:43 PM · Updated 1:56 PM"
    private func times(_ incident: StatusIncident) -> String {
        var parts: [String] = []
        if let started = incident.started { parts.append("Started \(Fmt.when(started, now: now))") }
        if let updated = incident.updated, updated != incident.started { parts.append("Updated \(Fmt.when(updated, now: now))") }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// "ChatGPT Work (slower than usual)", up to four, then "and 3 more".
    private var affected: String {
        let shown = report.affected.prefix(4).map { "\($0.name) (\($0.state))" }.joined(separator: ", ")
        let more = report.affected.count - 4
        return more > 0 ? shown + " and \(more) more" : shown
    }
}
