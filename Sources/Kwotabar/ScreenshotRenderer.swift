import AppKit
import SwiftUI
import KwotabarCore

/// The pictures on the GitHub page, drawn from the made-up numbers in Tools/screenshot-data (no real account):
///   swift build && .build/debug/Kwotabar --render-screenshots docs/images Tools/screenshot-data
extension PreviewRenderer {
    static func screenshots(out: URL, data: URL) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let commands = NoCommands()

        // Someone on Claude Pro who also uses Codex: what most people will see.
        func settings(_ style: MeterStyle = .ring, _ set: MeterSet = .main, _ amounts: AmountStyle = .used) -> AppSettings {
            let s = makeSettings(style, set, amounts)
            s.claudePlan = .pro
            s.claudePlanDetail = "Pro"
            return s
        }
        let base = settings()
        let status = StatusChecker(settings: base)
        let updates = UpdateChecker(settings: base)

        func claude(_ file: String) -> UsageController {
            let parsed = UsageParser.parse(try! Data(contentsOf: data.appendingPathComponent(file)))!
            let now = (parsed.snapshot.fiveHour?.resetsAt ?? Date()).addingTimeInterval(-4 * 3_600)
            return UsageController(previewSnapshot: parsed.snapshot, issues: parsed.issues, now: now,
                                   history: sampleHistory(ending: now, snapshot: parsed.snapshot), settings: base)
        }
        func codex(_ file: String) -> CodexController {
            let line = try! Data(contentsOf: data.appendingPathComponent(file))
            guard let reply = CodexRPC.reply(to: 2, line: line), case .ok(let snap) = CodexRPC.outcome(reply) else {
                fatalError("couldn't read \(file)")
            }
            let now = Date(timeIntervalSince1970: 1_797_190_000)
            return CodexController(preview: snap, status: .ok, now: now, history: sampleCodexHistory(ending: now), settings: base)
        }
        let calm = (claude: claude("claude-usage.json"), codex: codex("codex-ratelimits.json"))
        let busy = (claude: claude("claude-usage-busy.json"), codex: codex("codex-ratelimits-busy.json"))

        func dropdown(_ c: UsageController, _ x: CodexController, _ s: AppSettings) -> some View {
            PopoverView(controller: c, codex: x, settings: s, status: status, updates: updates, commands: commands)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        }

        // 1. The menu bar with the dropdown open, on a plain desktop.
        let heroSettings = settings(.ring, .main, .used)
        let hero = VStack(alignment: .trailing, spacing: 7) {
            HStack(spacing: 16) {
                Spacer()
                MenuBarLabel(controller: calm.claude, codex: calm.codex, settings: heroSettings)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.1)))
                Image(systemName: "wifi")
                Image(systemName: "magnifyingglass")
                Text("Sun Dec 13  10:10 AM")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.black.opacity(0.85))
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Color.white.opacity(0.55))
            dropdown(calm.claude, calm.codex, heroSettings)
                .shadow(color: .black.opacity(0.35), radius: 22, y: 10)
                .padding(.trailing, 170)
                .padding(.bottom, 44)
        }
        .background(Color(red: 0.72, green: 0.80, blue: 0.88))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .light)
        render(hero, width: 820, dark: false, transparent: true, to: out.appendingPathComponent("hero.png"))

        // 2. Pace warnings: bars, a busier week.
        render(dropdown(busy.claude, busy.codex, settings(.bar, .main, .used)).padding(24),
               width: PopoverView.width + 48, dark: true, transparent: true, to: out.appendingPathComponent("pace.png"))

        // 3. The notch view.
        render(NotchView(controller: calm.claude, codex: calm.codex, settings: settings(.ring, .main, .used),
                         topInset: 32, width: 540, onTap: {}),
               width: 540, dark: false, transparent: true, to: out.appendingPathComponent("notch.png"))

        // 4. Settings.
        for (page, height) in [(SettingsPage.appearance, 890.0), (.notifications, 905.0)] {
            render(SettingsView(settings: settings(.ring, .main, .left), controller: calm.claude, codex: calm.codex, notifier: Notifier(),
                                updates: updates, navigation: SettingsNavigation(page), commands: commands, hasNotchDisplay: true)
                       .toggleStyle(ActiveSwitchStyle())
                       .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)),
                   width: 760, height: height, dark: false, transparent: true,
                   to: out.appendingPathComponent("settings-\(page.rawValue).png"))
        }

        // 5. The first step of the welcome screen.
        render(WelcomeView(settings: settings(), controller: calm.claude, codex: calm.codex, commands: commands,
                           hasNotchDisplay: true, step: 1)
                   .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous)),
               width: WelcomeView.width, dark: false, transparent: true, to: out.appendingPathComponent("welcome.png"))
        print("screenshots written to \(out.path)")
    }
}

/// A switch drawn the way it looks in the window you're using: green when on. Pictures drawn off screen can only
/// show the grey of a window in the background, where a switch that's on looks off. Only used for screenshots.
private struct ActiveSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? Theme.accent : Color.primary.opacity(0.12))
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.3), radius: 0.6, y: 0.5)
                    .padding(1.5)
            }
            .frame(width: 26, height: 15)
        }
    }
}
