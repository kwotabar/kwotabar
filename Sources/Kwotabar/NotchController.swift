import AppKit
import Combine
import SwiftUI
import KwotabarCore

/// A view that reports when the mouse enters or leaves it.
final class HoverView: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onExit?() }
}

final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The optional panel that slides down under a MacBook's notch when you hover there.
@MainActor
final class NotchController {
    private let controller: UsageController
    private let codex: CodexController
    private let settings: AppSettings
    private let onClick: () -> Void
    private var trigger: NSPanel?
    private var panel: NSPanel?
    private var panelFrame = NSRect.zero
    private var notchHeight: CGFloat = 0
    private var notchRect = NSRect.zero
    private var screenTop: CGFloat = 0
    private var host: FirstClickHostingView<NotchView>?
    private var hideWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    /// True when any connected screen has a notch.
    static var notchScreen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil }
    }

    init(controller: UsageController, codex: CodexController, settings: AppSettings, onClick: @escaping () -> Void) {
        self.controller = controller
        self.codex = codex
        self.settings = settings
        self.onClick = onClick
        settings.$notchEnabled.removeDuplicates().sink { [weak self] _ in
            DispatchQueue.main.async { self?.rebuild() }
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.rebuild() }
            .store(in: &cancellables)
    }

    private func teardown() {
        hideWork?.cancel()
        trigger?.orderOut(nil)
        panel?.orderOut(nil)
        trigger = nil
        panel = nil
    }

    func rebuild() {
        teardown()
        guard settings.notchEnabled, let screen = Self.notchScreen,
              let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return }

        let frame = screen.frame
        notchHeight = screen.safeAreaInsets.top
        let notchWidth = max(120, frame.width - left.width - right.width)
        let notchX = frame.minX + left.width
        let notchRect = NSRect(x: notchX, y: frame.maxY - notchHeight, width: notchWidth, height: notchHeight)

        // An invisible strip exactly behind the notch (nothing there to click) that notices the mouse.
        let t = makePanel(frame: notchRect)
        let hover = HoverView(frame: NSRect(origin: .zero, size: notchRect.size))
        hover.wantsLayer = true
        hover.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.01).cgColor
        hover.onEnter = { [weak self] in self?.show() }
        hover.onExit = { [weak self] in self?.scheduleHide() }
        t.contentView = hover
        t.orderFrontRegardless()
        trigger = t

        // The summary panel, hidden until hover. Its size is worked out each time it opens.
        self.notchRect = notchRect
        screenTop = frame.maxY
        let p = makePanel(frame: NSRect(x: notchRect.midX - 240, y: frame.maxY - 120, width: 480, height: 120))
        let container = HoverView(frame: NSRect(origin: .zero, size: p.frame.size))
        container.onEnter = { [weak self] in self?.hideWork?.cancel() }
        container.onExit = { [weak self] in self?.scheduleHide() }
        let h = FirstClickHostingView(rootView: notchView(width: 480))
        h.frame = container.bounds
        h.autoresizingMask = [.width, .height]
        container.addSubview(h)
        p.contentView = container
        p.alphaValue = 0
        panel = p
        host = h
    }

    private func notchView(width: CGFloat) -> NotchView {
        NotchView(controller: controller, codex: codex, settings: settings, topInset: notchHeight, width: width) { [weak self] in
            self?.hide(animated: false)
            self?.onClick()
        }
    }

    /// How wide the panel needs to be for what it shows (two meters or every limit, rings or bars).
    static func baseWidth(_ settings: AppSettings) -> CGFloat {
        switch (settings.meterSet, settings.meterStyle) {
        case (.main, .ring): return 540
        case (.main, .bar): return 560
        case (.all, .ring): return 660
        case (.all, .bar): return 720
        }
    }

    /// Sizes the panel to what it shows now.
    private func layoutPanel() {
        guard let host else { return }
        let width = max(notchRect.width + 220, Self.baseWidth(settings))
        host.rootView = notchView(width: width)
        let height = ceil(host.fittingSize.height)
        panelFrame = NSRect(x: notchRect.midX - width / 2, y: screenTop - height, width: width, height: height)
    }

    private func makePanel(frame: NSRect) -> NSPanel {
        let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.ignoresMouseEvents = false
        p.isMovable = false
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        return p
    }

    private func show() {
        hideWork?.cancel()
        guard let panel, !panel.isVisible || panel.alphaValue < 1 else { return }
        layoutPanel()
        var start = panelFrame
        start.origin.y += 14
        panel.setFrame(start, display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(panelFrame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func scheduleHide() {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide(animated: true) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func hide(animated: Bool) {
        hideWork?.cancel()
        guard let panel, panel.isVisible else { return }
        guard animated else { panel.alphaValue = 0; panel.orderOut(nil); return }
        var end = panelFrame
        end.origin.y += 14
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().setFrame(end, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: {
            // Fully removed when hidden, so it can never block a click.
            Task { @MainActor in if panel.alphaValue < 0.01 { panel.orderOut(nil) } }
        })
    }
}

/// What the notch panel shows: the same meters as the dropdown, white on black.
struct NotchView: View {
    @ObservedObject var controller: UsageController
    @ObservedObject var codex: CodexController
    @ObservedObject var settings: AppSettings
    let topInset: CGFloat
    var width: CGFloat = 480
    let onTap: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: topInset)
            content
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 14)
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18, style: .continuous).fill(Color.black))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .environment(\.colorScheme, .dark)
        .environment(\.meterOnBlack, true)
        .tint(Theme.accent)
    }

    @ViewBuilder
    private var content: some View {
        let rows = MeterRows.make(controller, codex, settings)
        if settings.meterSet == .all && settings.meterStyle == .ring {
            HStack(alignment: .top, spacing: 26) {
                ForEach(rows) { area($0) }
            }
            .frame(maxWidth: .infinity)
        } else {
            // Side by side: one column each for Duet, the Claude plan and Codex.
            HStack(alignment: .top, spacing: 22) {
                ForEach(rows) { row in
                    area(row).frame(maxWidth: .infinity, alignment: settings.meterStyle == .ring ? .top : .topLeading)
                }
            }
        }
    }

    private func area(_ row: MeterRow) -> MeterArea {
        // A tap anywhere on the panel opens the dropdown.
        MeterArea(row: row, style: settings.meterStyle, set: settings.meterSet, layout: .column, onOpen: onTap, onSignIn: onTap)
    }
}
