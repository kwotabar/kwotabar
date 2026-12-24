import AppKit
import ServiceManagement
import SwiftUI
import KwotabarCore

/// The first-launch welcome: 1. which services, 2. sign in, 3. the look. Can be shown again from Settings.
struct WelcomeView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    let commands: AppCommands
    let hasNotchDisplay: Bool
    /// Closes the window.
    var onFinish: () -> Void = {}

    @State var step = 1
    @State private var useClaude = true
    @State private var useCodex = false
    @State private var codexTouched = false
    /// Menu bar apps are meant to keep running, so this starts on; it's applied when you click Done.
    @State private var openAtLogin = true
    /// On a Mac with a notch, the look's preview opens on the notch view (the dropdown was shown on step 2).
    @State private var previewNotch = true
    @State private var loaded = false

    static let width: CGFloat = 560

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to Kwotabar").font(.title2.weight(.semibold))
                Text(stepSubtitle).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.bottom, 18)

            Group {
                switch step {
                case 1: services
                case 2: signIn
                default: look
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)

            Spacer(minLength: 18)
            Divider().padding(.bottom, 14)
            buttons
        }
        .padding(24)
        .frame(width: Self.width)
        .frame(minHeight: 500)
        .tint(Theme.accent)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            useClaude = settings.claudeEnabled
            // Tick Codex when it's installed, or when it was already on.
            codex.lookAgain()
            useCodex = settings.codexEnabled && (codex.search.program != nil || codex.status == .ok)
            if !useClaude && !useCodex { useClaude = true }
        }
        .onChange(of: codex.search) { _, found in
            // Codex was installed while this window was open: tick it, unless you already chose.
            if found.program != nil, settings.codexEnabled, !codexTouched { useCodex = true }
        }
    }

    private var stepSubtitle: String {
        switch step {
        case 1: return "Step 1 of 3 · Which do you use? You can change this later in Settings."
        case 2: return "Step 2 of 3 · Sign in, so Kwotabar can see your limits."
        default: return "Step 3 of 3 · Pick the look. You can change this later in Settings."
        }
    }

    // MARK: Step 1

    private var services: some View {
        VStack(alignment: .leading, spacing: 10) {
            serviceCard(.claude, isOn: $useClaude, title: "Claude",
                        detail: "Plan limits and any promotional credit",
                        found: claudeAppFound ? "Claude app found" : "Uses your Claude account; no app needed")
            serviceCard(.codex, isOn: Binding(get: { useCodex }, set: { useCodex = $0; codexTouched = true }),
                        title: "Codex (from ChatGPT)",
                        detail: "Codex weekly and 5-hour limits",
                        found: codexFound)
            Caption("ChatGPT doesn't share usage numbers for regular chat, so Kwotabar shows your Codex limits.")
                .padding(.top, 4)
        }
    }

    private var claudeAppFound: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop") != nil
    }

    private var codexFound: String {
        switch codex.search {
        case .missing: return "Not found on this Mac. Install the ChatGPT app or the Codex tool first."
        case .cantRun: return "\(codex.foundIn) found, but it can't run on this Mac"
        case .found: return "\(codex.foundIn) found"
        }
    }

    private func serviceCard(_ service: Service, isOn: Binding<Bool>, title: String, detail: String, found: String) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 14) {
                AppIcon(service: service, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                    Text(found).font(.caption).foregroundStyle(.tertiary)
                }
                Spacer()
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isOn.wrappedValue ? Theme.accent : Color.secondary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(isOn.wrappedValue ? 0.06 : 0.025)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isOn.wrappedValue ? Theme.accent.opacity(0.7) : Color.primary.opacity(0.1), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    // MARK: Step 2

    private var signIn: some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings.claudeEnabled {
                signInRow(.claude, title: "Claude", state: claudeState) {
                    if controller.status == .signedOut {
                        Button("Sign in to Claude…") { commands.openSignIn() }.buttonStyle(.borderedProminent)
                    }
                }
            }
            if settings.codexEnabled {
                signInRow(.codex, title: "Codex", state: codexState) {
                    if codex.status == .signedOut { Button("Open ChatGPT") { commands.openChatGPT() } }
                }
            }
            Caption(settings.claudeEnabled
                    ? "You sign in on Claude's own page, so your password never passes through Kwotabar. Codex uses the sign-in you already have in the ChatGPT app or the Codex tool."
                    : "Codex uses the sign-in you already have in the ChatGPT app or the Codex tool. Kwotabar never sees it.")
                .padding(.top, 4)
        }
    }

    private enum RowState { case ok(String), waiting(String), action(String) }

    private var claudeState: RowState {
        switch controller.status {
        case .ok:
            return .ok(settings.claudePlanDetail.map { "Signed in · Claude \($0)" } ?? "Signed in")
        case .signedOut: return .action("Not signed in yet")
        case .starting: return .waiting("Checking…")
        case .offline: return .action("Offline. Check your internet connection.")
        case .failed(let m): return .action(m)
        }
    }

    private var codexState: RowState {
        switch codex.status {
        case .ok: return .ok(codex.snapshot?.planName.map { "Connected · ChatGPT \($0)" } ?? "Connected")
        case .starting, .off: return .waiting("Checking…")
        case .signedOut: return .action("Sign in to Codex in the ChatGPT app or the Codex tool")
        case .notInstalled: return .action("Not found. Install the ChatGPT app or the Codex tool.")
        case .cantRun: return .action(CodexController.cantRunMessage)
        case .offline: return .action("Offline. Check your internet connection.")
        case .failed(let m): return .action(m)
        }
    }

    private func signInRow<B: View>(_ service: Service, title: String, state: RowState,
                                    @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: 14) {
            AppIcon(service: service, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                switch state {
                case .ok(let t):
                    Label(t, systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Theme.good)
                case .waiting(let t):
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text(t).font(.callout).foregroundStyle(.secondary) }
                case .action(let t):
                    Text(t).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            button()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: Step 3

    private var look: some View {
        VStack(alignment: .leading, spacing: 14) {
            lookRow("Menu bar size") {
                Picker("", selection: $settings.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented)
                HStack(spacing: 10) {
                    ForEach(MenuBarStyle.allCases) { menuBarExample($0) }
                }
                Text("The icon takes the least room. It turns amber or red when any limit gets close.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            // Title and choice on one line, so the window also fits a small 13-inch screen.
            lookLine("Meter style") {
                Picker("", selection: $settings.meterStyle) {
                    ForEach(MeterStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 200)
            }
            lookLine("Show amounts as") {
                Picker("", selection: $settings.amountStyle) {
                    ForEach(AmountStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if hasNotchDisplay {
                Toggle("Show usage under the notch when the pointer is over it", isOn: $settings.notchEnabled)
            }
            HStack {
                Text("Preview").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                // On a Mac with a notch, the same look is used under the notch: preview either one.
                if hasNotchDisplay {
                    Picker("", selection: $previewNotch) {
                        Text("Dropdown").tag(false)
                        Text("Notch view").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            .padding(.top, 4)
            Group {
                if hasNotchDisplay && previewNotch {
                    NotchPreview(controller: controller, codex: codex, settings: settings, maxWidth: Self.width - 48)
                } else {
                    MetersContent(controller: controller, codex: codex, settings: settings, commands: commands)
                        .allowsHitTesting(false)
                        .padding(14)
                        .frame(width: PopoverView.width)
                        .dropdownLook(cornerRadius: 12)
                        .frame(maxWidth: .infinity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: settings.meterStyle)
            .animation(.easeInOut(duration: 0.2), value: settings.amountStyle)
            if hasNotchDisplay {
                Text(previewNotch ? "Appears when you move the pointer over the notch at the top of your screen."
                                  : "Opens when you click Kwotabar in the menu bar.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            Divider().padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Toggle("Open Kwotabar when you log in", isOn: $openAtLogin)
                Text("So it's in your menu bar after you restart your Mac. You can change this later in Settings.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The right end of a menu bar with Kwotabar in it. Clicking it picks that size.
    private func menuBarExample(_ style: MenuBarStyle) -> some View {
        HStack(spacing: 8) {
            MenuBarLabel(controller: controller, codex: codex, settings: settings, example: style)
            Image(systemName: "wifi")
        }
        .padding(.trailing, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
        .contentShape(Rectangle())
        .onTapGesture { settings.menuBarStyle = style }
        .accessibilityHidden(true)
    }

    private func lookLine<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack {
            Text(title).font(.callout.weight(.semibold))
            Spacer()
            control()
        }
    }

    private func lookRow<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.weight(.semibold))
            control()
        }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack {
            if step == 1 {
                Button("Skip Setup") { finish() }
            } else {
                Button("Back") { step -= 1 }
            }
            Spacer()
            if step < 3 {
                Button("Continue") {
                    if step == 1 { applyServices() }
                    step += 1
                }
                .keyboardShortcut(.defaultAction)
                .disabled(step == 1 && !useClaude && !useCodex)
            } else {
                Button("Done") {
                    applyOpenAtLogin()
                    finish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.large)
    }

    private func applyServices() {
        // Turn on first, then off: at least one must stay on.
        if useClaude { settings.setService(.claude, enabled: true) }
        if useCodex { settings.setService(.codex, enabled: true) }
        if !useClaude { settings.setService(.claude, enabled: false) }
        if !useCodex { settings.setService(.codex, enabled: false) }
    }

    /// Turns opening at login on or off, as chosen on the last step. macOS shows its own notice when it's added.
    private func applyOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if openAtLogin, service.status != .enabled {
                try service.register()
            } else if !openAtLogin, service.status == .enabled {
                try service.unregister()
            }
        } catch {
            log.notice("open at login: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func finish() {
        settings.welcomeCompleted = true
        onFinish()
    }
}

/// The notch view as the welcome screen shows it: hanging from a strip of menu bar with the notch,
/// drawn at its real width (so the text wraps the same) and scaled down to fit the window.
private struct NotchPreview: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    let maxWidth: CGFloat
    @State private var height: CGFloat = 0

    /// About as wide as the notch on a MacBook Pro.
    private static let notchWidth: CGFloat = 190

    var body: some View {
        let width = NotchController.baseWidth(settings)
        let scale = min(1, maxWidth / width)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.primary.opacity(0.08)
                Color.black.frame(width: Self.notchWidth)
                Color.primary.opacity(0.08)
            }
            .frame(height: 18)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8, style: .continuous))
            NotchView(controller: controller, codex: codex, settings: settings, topInset: 0, width: width, onTap: {})
                .allowsHitTesting(false)
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { Color.clear.preference(key: NotchPreviewHeight.self, value: $0.size.height) })
        .onPreferenceChange(NotchPreviewHeight.self) { height = $0 }
        .scaleEffect(scale, anchor: .top)
        .frame(width: width * scale, height: height * scale, alignment: .top)
        .frame(maxWidth: .infinity)
    }
}

private struct NotchPreviewHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
