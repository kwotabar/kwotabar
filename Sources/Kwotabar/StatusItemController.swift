import AppKit
import Combine
import SwiftUI
import KwotabarCore

/// The rings drawn in the menu bar: a circle for Claude, a rounded square for Codex.
enum RingImage {
    enum Style { case normal, warning, critical, inactive }
    enum Shape { case circle, roundedSquare }

    /// - Parameter fill: how much of the ring is drawn (0…1), starting at the top and going clockwise.
    static func make(fill fractionLeft: Double?, style: Style, shape: Shape = .circle, badge: String? = nil) -> NSImage {
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let lineWidth: CGFloat = 2.2
            let ring = rect.insetBy(dx: lineWidth / 2 + 0.5, dy: lineWidth / 2 + 0.5)
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let color: NSColor
            switch style {
            case .warning: color = .systemOrange
            case .critical: color = .systemRed
            case .normal, .inactive: color = .black
            }
            switch shape {
            case .circle:
                let track = NSBezierPath(ovalIn: ring)
                track.lineWidth = lineWidth
                color.withAlphaComponent(0.3).setStroke()
                track.stroke()
                if let f = fractionLeft, f > 0.001 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: ring.width / 2, startAngle: 90,
                                  endAngle: 90 - 360 * CGFloat(min(f, 0.9999)), clockwise: true)
                    arc.lineWidth = lineWidth
                    arc.lineCapStyle = .round
                    color.setStroke()
                    arc.stroke()
                }
            case .roundedSquare:
                let radius: CGFloat = 3.5
                let track = NSBezierPath(roundedRect: ring, xRadius: radius, yRadius: radius)
                track.lineWidth = lineWidth
                color.withAlphaComponent(0.3).setStroke()
                track.stroke()
                if let f = fractionLeft, f > 0.001 {
                    // Same path, drawn from the top middle clockwise, cut to length with a dash.
                    let r = ring, k = radius
                    let p = NSBezierPath()
                    p.move(to: NSPoint(x: r.midX, y: r.maxY))
                    p.appendArc(from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX, y: r.minY), radius: k)
                    p.appendArc(from: NSPoint(x: r.maxX, y: r.minY), to: NSPoint(x: r.minX, y: r.minY), radius: k)
                    p.appendArc(from: NSPoint(x: r.minX, y: r.minY), to: NSPoint(x: r.minX, y: r.maxY), radius: k)
                    p.appendArc(from: NSPoint(x: r.minX, y: r.maxY), to: NSPoint(x: r.midX, y: r.maxY), radius: k)
                    p.line(to: NSPoint(x: r.midX, y: r.maxY))
                    let length = 2 * (r.width + r.height) - 8 * k + 2 * .pi * k
                    let drawn = length * CGFloat(min(f, 0.9999))
                    p.setLineDash([drawn, length], count: 2, phase: 0)
                    p.lineWidth = lineWidth
                    p.lineCapStyle = .round
                    color.setStroke()
                    p.stroke()
                }
            }
            if let badge {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .heavy),
                                                            .foregroundColor: color]
                let s = NSAttributedString(string: badge, attributes: attrs)
                let b = s.size()
                s.draw(at: NSPoint(x: rect.midX - b.width / 2, y: rect.midY - b.height / 2))
            }
            return true
        }
        image.isTemplate = (style == .normal || style == .inactive)
        return image
    }
}

/// A SwiftUI view in the menu bar that lets clicks fall through to the menu bar button.
final class PassThroughHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Gives each icon and number in the menu bar its own hover tip ("Claude Duet: $7.44 used of $500"),
/// as areas on the menu bar button.
@MainActor
final class MenuBarTips: NSObject, NSViewToolTipOwner {
    weak var button: NSView?
    private var shown: [MenuBarTipArea] = []
    private var tipForTag: [NSView.ToolTipTag: String] = [:]

    func update(_ areas: [MenuBarTipArea]) {
        guard let button, areas != shown else { return }
        shown = areas
        button.removeAllToolTips()
        button.toolTip = nil
        tipForTag = [:]
        guard !areas.isEmpty else { button.toolTip = "Kwotabar"; return }
        for area in areas {
            // SwiftUI measures from the menu bar item's window. Covers the full height of the menu bar,
            // so the tip shows anywhere above or below the icon too.
            let inButton = button.convert(NSRect(x: area.rect.minX, y: 0, width: area.rect.width, height: 1), from: nil)
            let rect = NSRect(x: inButton.minX, y: 0, width: inButton.width, height: button.bounds.height)
            let tag = button.addToolTip(rect, owner: self, userData: nil)
            tipForTag[tag] = area.tip
        }
    }

    nonisolated func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint,
                          userData data: UnsafeMutableRawPointer?) -> String {
        MainActor.assumeIsolated { tipForTag[tag] ?? "Kwotabar" }
    }
}

/// The one menu bar item (Claude and Codex together) and its dropdown.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let item: NSStatusItem
    private let popover = NSPopover()
    private let state = PopoverState()
    private let controller: UsageController
    private let codex: CodexController
    private let settings: AppSettings
    private let commands: AppCommands
    private let label: MenuBarLabel
    private let tips = MenuBarTips()
    private let host: PassThroughHostingView<MenuBarLabel>
    private var cancellables = Set<AnyCancellable>()

    private let status: StatusChecker

    init(controller: UsageController, codex: CodexController, settings: AppSettings, status: StatusChecker,
         updates: UpdateChecker, commands: AppCommands) {
        self.status = status
        self.controller = controller
        self.codex = codex
        self.settings = settings
        self.commands = commands
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        label = MenuBarLabel(controller: controller, codex: codex, settings: settings, tips: tips)
        host = PassThroughHostingView(rootView: label)
        super.init()

        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.title = ""
            button.image = nil
            button.toolTip = "Kwotabar"
            host.frame = button.bounds
            host.autoresizingMask = [.width, .height]
            button.addSubview(host)
            tips.button = button
        }
        popover.behavior = .transient
        popover.animates = true
        // Black like the notch panel (see paintPopoverBlack): dark controls and bright text.
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self
        let holder = PopoverHost(rootView: PopoverView(controller: controller, codex: codex, settings: settings, status: status,
                                                       updates: updates, commands: commands, state: state))
        holder.popover = popover
        popover.contentViewController = holder
        state.willResize = { [weak holder] in MainActor.assumeIsolated { holder?.expectAnimatedResize() } }

        controller.objectWillChange.merge(with: settings.objectWillChange, codex.objectWillChange)
            .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateSize() }
            .store(in: &cancellables)
        updateSize()
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showMenu()
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    /// Opens the dropdown. `withHint` adds the one-time "Kwotabar lives here" line, after the welcome screen.
    func showPopover(withHint: Bool = false) {
        guard let button = item.button else { return }
        state.showHint = withHint
        NSApp.activate()
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        paintPopoverBlack()
        popover.contentViewController?.view.window?.makeKey()
        button.highlight(true)
        controller.refresh(.popover)
        codex.lookAgain()
        codex.refresh(.popover)
        status.checkIfStale()
    }

    func closePopover() { popover.performClose(nil) }

    /// NSPopover has no setting for its background colour: it draws a grey see-through frame of its own.
    /// So a black view goes into that frame, just behind the content, covering the frame and its arrow.
    private func paintPopoverBlack() {
        guard let contentView = popover.contentViewController?.view.window?.contentView,
              let frameView = contentView.superview else { return }
        let id = NSUserInterfaceItemIdentifier("KwotabarBlackBackground")
        guard !frameView.subviews.contains(where: { $0.identifier == id }) else { return }
        let black = NSView(frame: frameView.bounds)
        black.identifier = id
        black.wantsLayer = true
        black.layer?.backgroundColor = NSColor.black.cgColor
        black.autoresizingMask = [.width, .height]
        frameView.addSubview(black, positioned: .below, relativeTo: contentView)
    }

    func popoverDidClose(_ notification: Notification) {
        item.button?.highlight(false)
        state.showHint = false
        state.openStatus = []
    }

    private func updateSize() {
        host.invalidateIntrinsicContentSize()
        item.length = ceil(host.fittingSize.width)
        item.button?.setAccessibilityLabel(label.spoken)
    }

    // MARK: Right-click menu

    private func showMenu() {
        popover.performClose(nil)
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Details", action: #selector(menuDetails), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Refresh Now", action: #selector(menuRefresh), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Kwotabar", action: #selector(menuQuit), keyEquivalent: "q").target = self
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    @objc private func menuDetails() { commands.openDetails(nil) }
    @objc private func menuSettings() { commands.openSettings() }
    @objc private func menuRefresh() { commands.refreshNow() }
    @objc private func menuQuit() { commands.quit() }
}
