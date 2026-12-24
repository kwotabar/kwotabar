import AppKit
import SwiftUI
import KwotabarCore

/// Draws the dropdown, notch, details, settings and menu bar views from saved sample data into PNG
/// files, so the layout can be checked without signing in.
/// Usage: Kwotabar --render-previews <output folder> <usage.json> [<codex-….json> ...]
@MainActor
enum PreviewRenderer {
    final class NoCommands: AppCommands {
        func openSignIn() {}
        func openDetails(_ service: Service?) {}
        func openSettings() {}
        func openUsagePage() {}
        func openCodexUsagePage() {}
        func openChatGPT() {}
        func refreshNow() {}
        func quit() {}
        func openWelcome() {}
    }

    private static var settingsCount = 0

    static func makeSettings(_ style: MeterStyle = .ring, _ set: MeterSet = .main, _ amounts: AmountStyle = .left) -> AppSettings {
        settingsCount += 1
        let suite = "Kwotabar.previews.\(settingsCount)"
        UserDefaults().removePersistentDomain(forName: suite)
        let s = AppSettings(defaults: UserDefaults(suiteName: suite) ?? .standard)
        s.setService(.codex, enabled: true)
        s.claudePlan = .max
        s.claudePlanDetail = "Max 20x"
        s.meterStyle = style
        s.meterSet = set
        s.amountStyle = amounts
        return s
    }

    static func run(arguments: [String]) {
        guard arguments.count >= 2 else {
            print("usage: Kwotabar --render-previews <output folder> <usage.json> ...")
            return
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let out = URL(fileURLWithPath: arguments[0], isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let commands = NoCommands()
        let base = makeSettings()
        let calm = StatusChecker(settings: base)
        let updates = UpdateChecker(settings: base)

        // Codex samples are the files whose names start with "codex".
        let codexPaths = arguments.dropFirst().filter { URL(fileURLWithPath: $0).lastPathComponent.hasPrefix("codex") }
        let claudePaths = arguments.dropFirst().filter { !codexPaths.contains($0) }
        var codexByName: [String: CodexController] = [:]
        for path in codexPaths {
            let url = URL(fileURLWithPath: path)
            guard let data = try? Data(contentsOf: url), let reply = CodexRPC.reply(to: 2, line: data),
                  case .ok(let snap) = CodexRPC.outcome(reply) else {
                print("couldn't read \(path)")
                continue
            }
            let now = Date(timeIntervalSince1970: 1_797_190_000)
            codexByName[url.deletingPathExtension().lastPathComponent] =
                CodexController(preview: snap, status: .ok, now: now, history: sampleCodexHistory(ending: now), settings: base)
        }
        let quietCodex = codexByName.first { !$0.key.contains("busy") }?.value ?? codexByName.values.first
            ?? CodexController(preview: nil, status: .notInstalled, now: Date(), history: [], settings: base)
        let busyCodex = codexByName.first { $0.key.contains("busy") }?.value ?? quietCodex

        for path in claudePaths {
            let url = URL(fileURLWithPath: path)
            guard let data = try? Data(contentsOf: url), let parsed = UsageParser.parse(data) else {
                print("couldn't read \(path)")
                continue
            }
            let name = url.deletingPathExtension().lastPathComponent
            // "Now" is set relative to the sample so countdowns look like they did on that day.
            let now = (parsed.snapshot.fiveHour?.resetsAt ?? Date()).addingTimeInterval(-4 * 3_600)
            let history = sampleHistory(ending: now, snapshot: parsed.snapshot)
            let controller = UsageController(previewSnapshot: parsed.snapshot, issues: parsed.issues, now: now,
                                             history: history, settings: base)

            // A busier version of the same day, so warning lines show.
            var busy = parsed.snapshot
            if var d = busy.duet {
                let limit = d.limit ?? 500
                d.usedRaw = limit * 0.28
                d.remainingRaw = limit * 0.72
                d.dailyRemaining = (d.dailyLimit ?? 75) * 0.14
                busy.duet = d
            }
            let busyController = UsageController(previewSnapshot: busy, issues: [], now: now, history: history, settings: base)

            for style in MeterStyle.allCases {
                for set in MeterSet.allCases {
                    let tag = "\(style.rawValue)-\(set.rawValue)"
                    let st = makeSettings(style, set, .used)
                    render(PopoverView(controller: controller, codex: quietCodex, settings: st, status: calm, updates: updates, commands: commands),
                           width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-\(tag).png"))
                    render(PopoverView(controller: busyController, codex: busyCodex, settings: st, status: calm, updates: updates, commands: commands),
                           width: PopoverView.width, dark: true, to: out.appendingPathComponent("dropdown-\(name)-\(tag)-busy-dark.png"))
                    renderNotch(controller: busyController, codex: busyCodex, settings: st,
                                to: out.appendingPathComponent("notch-\(name)-\(tag)-busy.png"))
                }
            }
            render(PopoverView(controller: controller, codex: quietCodex, settings: makeSettings(.ring, .main, .left), status: calm,
                               updates: updates, commands: commands),
                   width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-ring-main-left.png"))
            // The first time, after the welcome screen: with the "Kwotabar lives here" line.
            let firstTime = PopoverState()
            firstTime.showHint = true
            render(PopoverView(controller: controller, codex: quietCodex, settings: makeSettings(), status: calm,
                               updates: updates, commands: commands, state: firstTime),
                   width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-first-time.png"))
            renderNotch(controller: controller, codex: quietCodex, settings: makeSettings(.ring, .main, .used),
                        to: out.appendingPathComponent("notch-\(name)-ring-main.png"))
            for dark in [false, true] {
                render(DashboardView(controller: controller, codex: busyCodex, settings: base, commands: commands, focus: DetailsFocus()),
                       width: 960, height: 1900, dark: dark, to: out.appendingPathComponent("details-\(name)-\(dark ? "dark" : "light").png"))
                renderMenuBar(controller: controller, codex: quietCodex, settings: makeSettings(.ring, .main, .used), dark: dark,
                              to: out.appendingPathComponent("menubar-\(name)-\(dark ? "dark" : "light").png"))
            }
            renderMenuBar(controller: busyController, codex: busyCodex, settings: makeSettings(.ring, .main, .used), dark: false,
                          to: out.appendingPathComponent("menubar-\(name)-busy.png"))
            for page in SettingsPage.allCases {
                render(SettingsView(settings: makeSettings(), controller: controller, codex: quietCodex, notifier: Notifier(),
                                    updates: updates, navigation: SettingsNavigation(page), commands: commands, hasNotchDisplay: true),
                       width: 760, height: 1180, dark: false, to: out.appendingPathComponent("settings-\(page.rawValue).png"))
            }
            // Someone who uses only Claude: the Codex page is off, and Codex is hidden everywhere.
            let claudeOnly = makeSettings(.ring, .main, .left)
            claudeOnly.setService(.codex, enabled: false)
            render(SettingsView(settings: claudeOnly, controller: controller, codex: quietCodex, notifier: Notifier(),
                                updates: updates, navigation: SettingsNavigation(.codex), commands: commands, hasNotchDisplay: true),
                   width: 760, height: 600, dark: false, to: out.appendingPathComponent("settings-codex-off.png"))
            render(PopoverView(controller: controller, codex: quietCodex, settings: claudeOnly, status: calm, updates: updates,
                               commands: commands),
                   width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-claude-only.png"))
            renderMenuBar(controller: controller, codex: quietCodex, settings: claudeOnly, dark: false,
                          to: out.appendingPathComponent("menubar-\(name)-claude-only.png"))
            // An outage on Claude's status page.
            let outage = StatusChecker(settings: base)
            outage.setPreview([.claude: .init(indicator: "major", description: "Partial System Outage")])
            render(PopoverView(controller: controller, codex: quietCodex, settings: makeSettings(.ring, .main, .left), status: outage,
                               updates: updates, commands: commands),
                   width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-outage.png"))
            // The OpenAI banner opened, with a real problem from OpenAI's status page.
            let openAI = StatusChecker(settings: base)
            openAI.setPreview([.codex: StatusSummary(
                indicator: "minor", description: "Partial System Degradation",
                incidents: [StatusIncident(id: "1", name: "Elevated error rates in ChatGPT, Codex", stage: "Monitoring",
                                           started: Date().addingTimeInterval(-2 * 3_600), updated: Date().addingTimeInterval(-1.8 * 3_600),
                                           latest: "We\u{2019}ve applied a mitigation and are monitoring the affected services to confirm recovery.")],
                affected: [AffectedPart(name: "ChatGPT Work", state: "slower than usual")])])
            let opened = PopoverState()
            opened.openStatus = [.codex]
            render(PopoverView(controller: controller, codex: quietCodex, settings: makeSettings(.ring, .main, .used), status: openAI,
                               updates: updates, commands: commands, state: opened),
                   width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-\(name)-outage-open.png"))
            // The welcome screen, all three steps.
            for step in 1...3 {
                render(WelcomeView(settings: makeSettings(), controller: controller, codex: quietCodex, commands: commands,
                                   hasNotchDisplay: true, step: step),
                       width: WelcomeView.width, dark: false, to: out.appendingPathComponent("welcome-\(step).png"))
            }
            // On a Mac without a notch, the last step has no notch choice or notch preview.
            render(WelcomeView(settings: makeSettings(), controller: controller, codex: quietCodex, commands: commands,
                               hasNotchDisplay: false, step: 3),
                   width: WelcomeView.width, dark: false, to: out.appendingPathComponent("welcome-3-no-notch.png"))
        }

        // States that need no sample.
        let signedOut = UsageController(previewSnapshot: nil, issues: [], now: Date(), history: [], status: .signedOut, settings: base)
        let codexSignedOut = CodexController(preview: nil, status: .signedOut, now: Date(), history: [], settings: base)
        render(PopoverView(controller: signedOut, codex: codexSignedOut, settings: base, status: calm, updates: updates, commands: commands),
               width: PopoverView.width, dark: false, to: out.appendingPathComponent("dropdown-signed-out.png"))
        render(WelcomeView(settings: base, controller: signedOut, codex: codexSignedOut, commands: commands, hasNotchDisplay: true, step: 3),
               width: WelcomeView.width, dark: false, to: out.appendingPathComponent("welcome-3-signed-out.png"))
        renderMenuBar(controller: signedOut, codex: codexSignedOut, settings: base, dark: false,
                      to: out.appendingPathComponent("menubar-signed-out.png"))
        print("previews written to \(out.path)")
    }

    static func renderNotch(controller: UsageController, codex: CodexController, settings: AppSettings, to url: URL) {
        let width = NotchController.baseWidth(settings)
        // Drawn with the Mac in light mode, as most people (and Mike) use it; the panel itself is always black.
        render(NotchView(controller: controller, codex: codex, settings: settings, topInset: 32, width: width, onTap: {}),
               width: width, dark: false, to: url)
    }

    static func renderMenuBar(controller: UsageController, codex: CodexController, settings: AppSettings, dark: Bool, to url: URL) {
        for style in MenuBarStyle.allCases {
            settings.menuBarStyle = style
            let file = url.deletingPathExtension().lastPathComponent + "-\(style.rawValue).png"
            drawMenuBar(controller: controller, codex: codex, settings: settings, dark: dark,
                        to: url.deletingLastPathComponent().appendingPathComponent(file))
        }
        settings.menuBarStyle = .icon
    }

    private static func drawMenuBar(controller: UsageController, codex: CodexController, settings: AppSettings, dark: Bool, to url: URL) {
        let bar = HStack(spacing: 14) {
            Spacer()
            MenuBarLabel(controller: controller, codex: codex, settings: settings)
            Image(systemName: "wifi")
            Text("Sun Dec 13  10:15 AM")
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(dark ? Color(white: 0.14) : Color(white: 0.93))
        render(bar, width: 460, dark: dark, to: url)
    }

    /// Ten days of made-up readings, used only to draw the dashboard charts in previews.
    static func sampleHistory(ending now: Date, snapshot: UsageSnapshot) -> [HistoryRecord] {
        var out: [HistoryRecord] = []
        let weekEnd = snapshot.duet?.resetsAt ?? now.addingTimeInterval(3 * 86_400)
        var t = now.addingTimeInterval(-10 * 86_400)
        while t <= now {
            let end = t < weekEnd.addingTimeInterval(-7 * 86_400) ? weekEnd.addingTimeInterval(-7 * 86_400) : weekEnd
            let elapsed = max(0, t.timeIntervalSince(end.addingTimeInterval(-7 * 86_400))) / 86_400
            let hour = Calendar.current.component(.hour, from: t)
            let active = hour >= 8 && hour <= 22
            let used = min(500, elapsed * 38 + (active ? Double(hour) : 0))
            let weekly = min(100, elapsed * 9)
            let five = active ? Double((hour * 7) % 60) : 0
            out.append(HistoryRecord(date: t, fiveHour: five, weekly: weekly, weeklyResets: end, duetLimit: 500,
                                     duetUsed: used, duetResets: end, dailyLimit: 75, dailyRemaining: 60,
                                     breakdown: ["claude_code": weekly * 0.9, "chat": weekly * 0.05, "cowork": weekly * 0.03,
                                                 "claude_duet": weekly * 0.02, "other": 0],
                                     creditsOn: false))
            t = t.addingTimeInterval(1_800)
        }
        return out
    }

    /// Made-up Codex readings, used only to draw the dashboard chart in previews.
    static func sampleCodexHistory(ending now: Date) -> [CodexHistoryRecord] {
        var out: [CodexHistoryRecord] = []
        var t = now.addingTimeInterval(-6 * 86_400)
        while t <= now {
            let elapsed = (t.timeIntervalSince(now) + 6 * 86_400) / 86_400
            let hour = Calendar.current.component(.hour, from: t)
            out.append(CodexHistoryRecord(date: t, weekly: min(100, elapsed * 6),
                                          fiveHour: hour >= 9 && hour <= 21 ? Double((hour * 9) % 70) : 0, credits: 100))
            t = t.addingTimeInterval(1_800)
        }
        return out
    }

    static func render<V: View>(_ view: V, width: CGFloat, height: CGFloat? = nil, dark: Bool, transparent: Bool = false, to url: URL) {
        let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: height == nil))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let size = NSSize(width: width, height: height ?? max(40, host.fittingSize.height))
        let window = ActiveLookingWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = host.appearance
        window.backgroundColor = transparent ? .clear : (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.97, alpha: 1))
        window.isOpaque = !transparent
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        host.wantsLayer = true
        host.layer?.backgroundColor = window.backgroundColor.cgColor
        var png: Data?
        appearance.performAsCurrentDrawingAppearance {
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: rep)
            png = rep.representation(using: .png, properties: [:])
        }
        guard let png else { return }
        try? png.write(to: url)
    }
}

/// A window that says it's the active one, so switches and selections are drawn in colour, as on screen,
/// rather than in the grey of a window in the background. Only used for drawing previews.
private final class ActiveLookingWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
}
