import ServiceManagement
import SwiftUI
import KwotabarCore

/// The pages in the Settings sidebar.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, notifications, claude, codex, history, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .notifications: return "Notifications"
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .history: return "History"
        case .about: return "About"
        }
    }

    var subtitle: String {
        switch self {
        case .general: return "Startup and how often Kwotabar checks for new numbers."
        case .appearance: return "How the menu bar, the dropdown and the notch view look."
        case .notifications: return "Which alerts Kwotabar sends you."
        case .claude: return "Your Claude plan and sign-in."
        case .codex: return "Your Codex limits from ChatGPT."
        case .history: return "The numbers saved for the charts in Details."
        case .about: return "Version, updates and help."
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .notifications: return "bell.badge"
        case .claude, .codex: return ""
        case .history: return "clock.arrow.circlepath"
        case .about: return "info.circle"
        }
    }
}

/// Which Settings page is showing, so the menu and the dropdown can open a given page.
@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage? = .general
    init(_ page: SettingsPage = .general) { self.page = page }
}

/// Settings: a sidebar of pages on the left, the chosen page on the right.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var notifier: Notifier
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var navigation: SettingsNavigation
    let commands: AppCommands
    let hasNotchDisplay: Bool

    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var confirmSignOut = false
    @State private var confirmClear = false
    @State private var historyCount = 0
    @State private var copiedDetails = false

    private var page: SettingsPage? { navigation.page }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 700, minHeight: 460)
        .tint(Theme.accent)
        .onAppear {
            loginStatus = SMAppService.mainApp.status
            historyCount = controller.historyCount
            notifier.refreshAuthorization()
        }
        .onChange(of: controller.historyVersion) { _, _ in historyCount = controller.historyCount }
        .alert("Sign out of Claude in Kwotabar?", isPresented: $confirmSignOut) {
            Button("Sign Out", role: .destructive) { Task { await controller.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears only Kwotabar's own web data. You'll need to sign in again to see your usage.")
        }
        .alert("Clear all saved history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) {
                controller.clearHistory()
                historyCount = controller.historyCount
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the saved numbers used for the charts in Details. It can't be undone.")
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $navigation.page) {
                Section {
                    ForEach([SettingsPage.general, .appearance, .notifications]) { row($0) }
                }
                Section("Services") {
                    ForEach([SettingsPage.claude, .codex]) { row($0) }
                }
                Section {
                    row(.history)
                    row(.about)
                }
            }
            .listStyle(.sidebar)
            Divider()
            Button {
                commands.quit()
            } label: {
                Label("Quit Kwotabar", systemImage: "power")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .padding(12)
        }
        .frame(width: 200)
    }

    private func row(_ p: SettingsPage) -> some View {
        Label {
            HStack {
                Text(p.title)
                if (p == .claude && !settings.claudeEnabled) || (p == .codex && !settings.codexEnabled) {
                    Spacer()
                    Text("Off").font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
            }
        } icon: {
            switch p {
            case .claude: AppIcon(service: .claude, size: 18)
            case .codex: AppIcon(service: .codex, size: 18)
            default: Image(systemName: p.systemImage)
            }
        }
        .tag(p)
    }

    // MARK: Pages

    @ViewBuilder
    private var detail: some View {
        let p = page ?? .general
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title).font(.title2.weight(.semibold))
                Text(p.subtitle).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 4)
            Form {
                switch p {
                case .general: general
                case .appearance: appearance
                case .notifications: notifications
                case .claude: claudeAccount
                case .codex: codexPage
                case .history: history
                case .about: about
                }
            }
            .formStyle(.grouped)
        }
    }

    // MARK: General

    @ViewBuilder
    private var general: some View {
        Section {
            Toggle("Open Kwotabar when you log in", isOn: launchAtLogin)
            if loginStatus == .requiresApproval {
                HStack {
                    Caption("Approve Kwotabar in System Settings → General → Login Items.")
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                }
            }
            if let loginError { Caption(loginError, color: Theme.critical) }
        }
        Section {
            Picker("Check for new numbers every", selection: $settings.refreshMinutes) {
                ForEach(AppSettings.refreshChoices, id: \.self) { Text("\($0) minutes").tag($0) }
            }
        } footer: {
            Caption("Opening the dropdown also checks, at most once a minute.")
        }
        Section {
            HStack {
                Caption("Go through the three setup steps again: which services, sign-in and the look.")
                Spacer()
                Button("Show Welcome Screen") { commands.openWelcome() }
            }
        }
    }

    // MARK: Appearance

    @ViewBuilder
    private var appearance: some View {
        Section {
            MetersContent(controller: controller, codex: codex, settings: settings, commands: commands)
                .allowsHitTesting(false)
                .padding(14)
                .frame(width: PopoverView.width)
                .dropdownLook(cornerRadius: 12)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .animation(.easeInOut(duration: 0.2), value: settings.meterStyle)
                .animation(.easeInOut(duration: 0.2), value: settings.meterSet)
        } header: {
            Text("Preview of the dropdown")
        }
        Section {
            Picker("Meter style", selection: $settings.meterStyle) {
                ForEach(MeterStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Meters to show", selection: $settings.meterSet) {
                ForEach(MeterSet.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Show amounts as", selection: $settings.amountStyle) {
                ForEach(AmountStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Meters in the dropdown and notch")
        } footer: {
            Caption("Main: one meter for each service, with the 5-hour session under the weekly limit. All limits: every meter. The small mark on each meter shows where an even pace would be.")
        }
        Section {
            Picker("Menu bar size", selection: $settings.menuBarStyle) {
                ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            LabeledContent("Preview") {
                MenuBarLabel(controller: controller, codex: codex, settings: settings)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
            if settings.menuBarStyle == .numbers && settings.claudeEnabled && hasDuet {
                menuToggle(.duet, "Duet credit", "dollars", isOn: $settings.menuShowDuet)
            }
            if settings.menuBarStyle == .numbers && settings.claudeEnabled {
                menuToggle(.plan, MeterKind.planTitle(settings.claudePlan), "weekly %", isOn: $settings.menuShowPlan)
            }
            if settings.menuBarStyle == .numbers && settings.codexEnabled {
                menuToggle(.codex, "Codex", "weekly %", isOn: $settings.menuShowCodex)
            }
        } header: {
            Text("Show in the menu bar")
        } footer: {
            Caption((settings.menuBarStyle == .icon
                     ? "The icon takes the least room. It turns amber or red when any limit gets close. Click it for your numbers."
                     : "A number turns amber or red when one of its limits gets close.") + offServicesNote)
        }
        Section {
            Toggle("Show usage under the notch on hover", isOn: $settings.notchEnabled)
        } header: {
            Text("Notch")
        } footer: {
            Caption(hasNotchDisplay
                    ? "Move the pointer to the notch at the top of the screen to see your meters side by side. Click to open the dropdown."
                    : "Only works on a screen with a notch. None is connected right now.")
        }
    }

    private func menuToggle(_ kind: MeterKind, _ title: String, _ shows: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 8) {
                AppIcon(service: kind.service, size: 16)
                Text(title)
                Text(shows).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Notifications

    @ViewBuilder
    private var notifications: some View {
        if notifier.authorization == .denied {
            Section {
                HStack {
                    Caption("Notifications are turned off for Kwotabar in System Settings.", color: Theme.critical)
                    Spacer()
                    Button("Open Notification Settings") { notifier.openSystemSettings() }.controlSize(.small)
                }
            }
        }
        Section {
            HStack {
                alertToggle(.planReminder)
                Spacer()
                Picker("", selection: $settings.reminderLeftPercent) {
                    ForEach(AppSettings.reminderChoices, id: \.self) { Text("\($0)% or more left").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!settings.isEnabled(.planReminder))
            }
            HStack {
                alertToggle(.weeklyRecap)
                Spacer()
                Picker("", selection: $settings.recapWeekday) {
                    ForEach(1...7, id: \.self) { Text("\(Self.weekdayName($0)) evening").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .disabled(!settings.isEnabled(.weeklyRecap))
            }
            alertToggle(.paceWarning)
        } header: {
            Text("Make the most of your plan")
        } footer: {
            Caption("Kwotabar works these out from your own numbers on your Mac. Nothing is sent anywhere.")
        }
        Section {
            alertToggle(.outage)
        } header: {
            Text("Service status")
        } footer: {
            Caption("Checks Anthropic's and OpenAI's public status pages every 10 minutes. Nothing about you is sent.")
        }
        if settings.claudeEnabled && hasDuet {
            Section {
                thresholdRow("Weekly credit used", [.duet50, .duet75, .duet90, .duet100])
                thresholdRow("24-hour limit used", [.daily75, .daily100])
                alertToggle(.promoEnding)
                alertToggle(.promoEnded)
            } header: {
                serviceHeader(.claude, "Claude Duet")
            }
        }
        if settings.claudeEnabled {
            Section {
                thresholdRow("Weekly limit used", [.weekly75, .weekly90])
                thresholdRow("5-hour session used", [.session80, .session100])
                alertToggle(.creditsOn)
            } header: {
                serviceHeader(.claude, MeterKind.planTitle(settings.claudePlan))
            }
        }
        if settings.codexEnabled {
            Section {
                thresholdRow("Weekly limit used", [.codexWeekly75, .codexWeekly90, .codexWeekly100])
                thresholdRow("5-hour limit used", [.codexSession80, .codexSession100])
                alertToggle(.codexResetExpiring)
            } header: {
                serviceHeader(.codex, "Codex")
            }
        }
        Section {
            if settings.claudeEnabled { alertToggle(.signedOut) }
            if settings.codexEnabled { alertToggle(.codexSignedOut) }
            alertToggle(.formatChanged)
        } header: {
            Text("Sign-in and problems")
        } footer: {
            Caption("Each alert is sent at most once per reset window. Clicking an alert opens the dropdown." + offServicesNote)
        }
    }

    static func weekdayName(_ day: Int) -> String {
        let names = Calendar.current.weekdaySymbols
        return names.indices.contains(day - 1) ? names[day - 1] : "Sunday"
    }

    /// Whether this account has (or had) Claude Duet promotional credit.
    private var hasDuet: Bool { controller.snapshot?.duet != nil || controller.promotionEndsAt != nil }

    /// " Codex is off, so its settings are hidden."
    private var offServicesNote: String {
        if !settings.claudeEnabled { return " Claude is off, so its settings are hidden." }
        if !settings.codexEnabled { return " Codex is off, so its settings are hidden." }
        return ""
    }

    private func alertToggle(_ id: AlertID) -> some View {
        Toggle(id.settingsLabel, isOn: alertBinding(id))
    }

    private func serviceHeader(_ service: Service, _ title: String) -> some View {
        HStack(spacing: 6) {
            AppIcon(service: service, size: 14)
            Text(title)
        }
    }

    /// The on/off switch at the top of a service's page.
    @ViewBuilder
    private func serviceSwitch(_ service: Service) -> some View {
        let name = service == .claude ? "Claude" : "Codex"
        let other = service == .claude ? "Codex" : "Claude"
        let isOnlyOne = settings.isEnabled(service) && !settings.isEnabled(service == .claude ? .codex : .claude)
        Section {
            Toggle("Show \(name) usage", isOn: Binding(get: { settings.isEnabled(service) },
                                                     set: { settings.setService(service, enabled: $0) }))
                .disabled(isOnlyOne)
        } footer: {
            if isOnlyOne {
                Caption("Kwotabar needs at least one service. Turn on \(other) first if you want to turn \(name) off.")
            } else if settings.isEnabled(service) {
                Caption("Turn off to hide \(name) everywhere: menu bar, dropdown, notch and alerts.")
            } else {
                Caption(service == .claude
                        ? "Turn on if you use Claude. Nothing about Claude shows anywhere while this is off."
                        : "Turn on if you use Codex in the ChatGPT app or the Codex tool. Nothing about Codex shows anywhere while this is off.")
            }
        }
    }

    // MARK: Claude

    @ViewBuilder
    private var claudeAccount: some View {
        serviceSwitch(.claude)
        if settings.claudeEnabled { claudeDetails }
    }

    /// "Weekly, 5-hour session, Duet credit"
    private var claudeMeters: String {
        var parts: [String] = []
        if let s = controller.snapshot {
            if s.sevenDay != nil { parts.append("Weekly") }
            if s.fiveHour != nil { parts.append("5-hour session") }
            if !s.scoped.isEmpty { parts.append("model limits") }
            if s.duet != nil && !controller.promotionOver { parts.append("Duet credit") }
        }
        return parts.isEmpty ? "Shown after the first check" : parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var claudeDetails: some View {
        Section {
            if controller.status == .signedOut {
                LabeledContent("Status") { Text("Signed out").foregroundStyle(.secondary) }
                Button("Sign in to Claude…") { commands.openSignIn() }
            } else {
                LabeledContent("Status") { Text(controller.snapshot == nil ? "Checking…" : "Signed in").foregroundStyle(.secondary) }
                LabeledContent("Plan") {
                    Text(settings.claudePlanDetail.map { "Claude \($0)" } ?? (controller.snapshot == nil ? "Checking…" : "Not recognized"))
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Meters for this plan") { Text(claudeMeters).foregroundStyle(.secondary) }
                if controller.organizations.count > 1 {
                    Picker("Organization", selection: organization) {
                        ForEach(controller.organizations) { org in
                            Text(org.name + (org.planDetail.map { " (\($0))" } ?? ""))
                                .tag(Optional(org.id))
                        }
                    }
                } else if let org = controller.organizations.first {
                    LabeledContent("Organization") { Text(org.name) }
                }
                HStack {
                    Button("Find Organizations Again") { controller.rediscoverOrganizations() }
                    Spacer()
                    Button("Sign Out…", role: .destructive) { confirmSignOut = true }
                }
            }
        } header: {
            Text("Account")
        } footer: {
            Caption("You sign in on Claude's own page, so your password never passes through Kwotabar. Signing out clears only Kwotabar's own web data. Your web browsers stay signed in.")
        }
        Section {
            HStack {
                Button("Open Claude Usage Page") { commands.openUsagePage() }
                Button("Show Claude Details") { commands.openDetails(.claude) }
                Spacer()
            }
        }
    }

    // MARK: Codex

    @ViewBuilder
    private var codexPage: some View {
        serviceSwitch(.codex)
            .onAppear { codex.lookAgain() }
        if settings.codexEnabled {
            Section {
                LabeledContent("Status") {
                    Text(codexStatus).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                if let plan = codex.snapshot?.planName {
                    LabeledContent("Plan") { Text("ChatGPT \(plan)").foregroundStyle(.secondary) }
                }
                LabeledContent("Codex found in") { Text(codex.foundIn).foregroundStyle(.secondary) }
                if codex.status == .signedOut {
                    Button("Open ChatGPT") { commands.openChatGPT() }
                }
            } header: {
                Text("Account")
            } footer: {
                Caption("Kwotabar asks Codex for your limits, read-only. Your Codex login stays with Codex: Kwotabar never reads or stores it. ChatGPT doesn't share usage numbers for regular chat, so Kwotabar shows your Codex limits.")
            }
        }
        if settings.codexEnabled {
            Section {
                HStack {
                    Button("Open Codex Usage Page") { commands.openCodexUsagePage() }
                    Button("Show Codex Details") { commands.openDetails(.codex) }
                    Spacer()
                }
            }
        }
    }

    private var codexStatus: String {
        switch codex.status {
        case .off: return "Off"
        case .starting: return "Checking…"
        case .ok: return "Connected"
        case .notInstalled: return "Not found. Install the ChatGPT app or the Codex tool."
        case .cantRun: return CodexController.cantRunMessage
        case .signedOut: return "Signed out. Sign in to Codex in the ChatGPT app or the Codex tool."
        case .offline: return "Offline"
        case .failed(let m): return m
        }
    }


    // MARK: History

    @ViewBuilder
    private var history: some View {
        Section {
            LabeledContent("Saved snapshots") { Text("\(historyCount)").monospacedDigit() }
            HStack {
                Button("Show Charts in Details") { commands.openDetails(nil) }
                Spacer()
                Button("Clear History…", role: .destructive) { confirmClear = true }
                    .disabled(historyCount == 0)
            }
        } footer: {
            Caption("Numbers only, no account details. Kept for 90 days on this Mac.")
        }
    }

    // MARK: About

    @ViewBuilder
    private var about: some View {
        Section {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage ?? NSImage())
                    .resizable().frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Kwotabar").font(.title3.weight(.semibold))
                    Text("Version \(UpdateChecker.currentVersion) (\(UpdateChecker.currentBuild))").foregroundStyle(.secondary)
                    Text("The friendly, private usage meter for everyday Claude and Codex users.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        }
        Section {
            Toggle("Check for updates automatically", isOn: $settings.checkForUpdates)
            LabeledContent("Status") {
                HStack(spacing: 8) {
                    if updates.state == .checking { ProgressView().controlSize(.small) }
                    Text(updateStatus).foregroundStyle(.secondary)
                }
            }
            HStack {
                if let update = updates.updateAvailable {
                    Button("Download Kwotabar \(update.version)") { NSWorkspace.shared.open(update.page) }
                        .buttonStyle(.borderedProminent)
                }
                Spacer()
                Button("Check Now") { updates.check() }.disabled(updates.state == .checking)
            }
        } header: {
            Text("Updates")
        } footer: {
            Caption("Looks at Kwotabar's public release page on GitHub once a day. It never downloads or installs anything by itself.")
        }
        Section {
            linkRow("Kwotabar on GitHub", "chevron.left.forwardslash.chevron.right", UpdateChecker.projectPage)
            linkRow("Privacy", "hand.raised", UpdateChecker.privacyPage)
            linkRow("Report a problem", "exclamationmark.bubble", UpdateChecker.newIssuePage)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Copy details for a problem report")
                    Caption("Version, macOS, Mac type and which services are on. No account details.")
                }
                Spacer()
                Button(copiedDetails ? "Copied" : "Copy Details") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(problemDetails, forType: .string)
                    copiedDetails = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedDetails = false }
                }
            }
        } header: {
            Text("Help")
        }
        Section {
            Caption("Kwotabar is free and open source (MIT license). It isn't made by or affiliated with Anthropic or OpenAI. Claude is a trademark of Anthropic. ChatGPT and Codex are trademarks of OpenAI. Their app icons are shown only to label whose usage is whose.")
        }
    }

    private func linkRow(_ title: String, _ icon: String, _ url: URL) -> some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var updateStatus: String {
        switch updates.state {
        case .idle: return updates.lastChecked.map { "Checked \(Fmt.ago($0, now: Date()))" } ?? "Not checked yet"
        case .checking: return "Checking…"
        case .upToDate: return "Kwotabar is up to date"
        case .available(let v, _): return "Version \(v) is available"
        case .noReleases: return "No releases published yet"
        case .failed: return "Couldn't reach GitHub. Try again later."
        }
    }

    /// Sent with a problem report, only when you paste it.
    private var problemDetails: String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        var arch = "Apple chip"
        #if arch(x86_64)
        arch = "Intel"
        #endif
        func claudeState() -> String {
            guard settings.claudeEnabled else { return "off" }
            switch controller.status {
            case .ok: return "on, signed in"
            case .signedOut: return "on, signed out"
            case .offline: return "on, offline"
            case .starting: return "on, starting"
            case .failed(let m): return "on, problem: \(m)"
            }
        }
        func codexState() -> String {
            guard settings.codexEnabled else { return "off" }
            switch codex.status {
            case .ok: return "on, connected"
            case .off: return "off"
            case .starting: return "on, starting"
            case .notInstalled: return "on, not found"
            case .cantRun: return "on, found but made for the other kind of chip"
            case .signedOut: return "on, signed out"
            case .offline: return "on, offline"
            case .failed(let m): return "on, problem: \(m)"
            }
        }
        return """
        Kwotabar \(UpdateChecker.currentVersion) (\(UpdateChecker.currentBuild))
        macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion), \(arch)
        Claude: \(claudeState())
        Codex: \(codexState())\(settings.codexEnabled ? " (" + codex.foundIn + ")" : "")
        Look: \(settings.meterStyle.title), \(settings.meterSet.title), \(settings.amountStyle.title), notch \(settings.notchEnabled ? "on" : "off")
        """
    }

    // MARK: Helpers

    private var organization: Binding<String?> {
        Binding(get: { settings.selectedOrganizationID },
                set: { if let id = $0 { controller.selectOrganization(id) } })
    }

    private var launchAtLogin: Binding<Bool> {
        Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                set: { on in
                    loginError = nil
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        loginError = "Couldn't change this: \(error.localizedDescription)"
                    }
                    loginStatus = SMAppService.mainApp.status
                })
    }

    private func alertBinding(_ id: AlertID) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(id) }, set: { settings.setAlert(id, enabled: $0) })
    }

    private func thresholdRow(_ title: String, _ ids: [AlertID]) -> some View {
        LabeledContent(title) {
            HStack(spacing: 12) {
                ForEach(ids, id: \.self) { id in
                    Toggle(id.settingsLabel, isOn: alertBinding(id)).toggleStyle(.checkbox)
                }
            }
        }
    }
}
