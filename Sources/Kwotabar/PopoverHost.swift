import AppKit
import QuartzCore
import SwiftUI

/// Holds the dropdown's SwiftUI content and keeps the dropdown's size in step with it.
///
/// Left to itself, NSPopover jumps to its new size in one frame while SwiftUI is still animating the
/// contents, so the edge and the contents drift apart and the contents slide around inside (the jerk
/// when a status banner opens or closes). Here the contents are pinned to the top and only clipped,
/// and for an animated change the dropdown's edge moves frame by frame on the same curve, at the same
/// time, as SwiftUI moves the contents. Other size changes (new numbers arriving) still apply at once.
///
/// The SwiftUI view is always much taller than the dropdown (the extra is empty and clipped), so
/// SwiftUI never lays the contents out in too little room, which would squeeze or re-centre them.
@MainActor
final class PopoverHost: NSViewController {
    weak var popover: NSPopover?

    private let contentView: NSView
    private let idealSize: () -> NSSize
    private var link: CADisplayLink?
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var startTime: CFTimeInterval = 0
    private var pendingStart: CFTimeInterval?
    private var checkScheduled = false

    init<Content: View>(rootView: Content) {
        let hosting = WatchedHostingView(rootView: rootView)
        hosting.sizingOptions = [.intrinsicContentSize]
        contentView = hosting
        idealSize = { hosting.intrinsicContentSize }
        super.init(nibName: nil, bundle: nil)
        hosting.onIdealSizeChange = { [weak self] in
            MainActor.assumeIsolated { self?.scheduleCheck() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func loadView() {
        let holder = TopDownView()
        holder.clipsToBounds = true
        let size = currentIdealSize() ?? contentView.fittingSize
        holder.frame = NSRect(origin: .zero, size: size)
        contentView.frame = roomyFrame(for: size)
        contentView.autoresizingMask = [.width]
        holder.addSubview(contentView)
        view = holder
    }

    /// Called just before an animated change (the status banner opening or closing), so the size
    /// change that follows moves smoothly with it, starting at the same moment.
    func expectAnimatedResize() {
        pendingStart = CACurrentMediaTime()
        scheduleCheck()
    }

    private func currentIdealSize() -> NSSize? {
        let size = idealSize()
        guard size.width > 0, size.height > 0, size.width < 10_000, size.height < 10_000 else { return nil }
        return NSSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    /// SwiftUI reports size changes in the middle of its own update: look once it has finished.
    private func scheduleCheck() {
        guard !checkScheduled else { return }
        checkScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.checkScheduled = false
            self.contentSizeChanged()
        }
    }

    private func contentSizeChanged() {
        guard let size = currentIdealSize() else { return }
        guard let popover, popover.isShown else {
            stop()
            pendingStart = nil
            apply(size)
            return
        }
        if let begin = pendingStart, CACurrentMediaTime() - begin < 0.2 {
            pendingStart = nil
            guard size.height != popover.contentSize.height else { return }
            from = popover.contentSize.height
            to = size.height
            startTime = begin
            contentView.frame = roomyFrame(for: size)
            start()
        } else if link != nil {
            to = size.height
            contentView.frame = roomyFrame(for: size)
        } else if size != popover.contentSize {
            apply(size)
        }
    }

    private func apply(_ size: NSSize) {
        contentView.frame = roomyFrame(for: size)
        setPopoverSize(size)
    }

    /// Pinned to the top, as tall as the tallest screen or the contents, whichever is more.
    private func roomyFrame(for size: NSSize) -> NSRect {
        let tallest = NSScreen.screens.map(\.frame.height).max() ?? 1_200
        return NSRect(x: 0, y: 0, width: size.width, height: max(size.height, tallest, 1_200))
    }

    private func setPopoverSize(_ size: NSSize) {
        guard let popover else { view.setFrameSize(size); return }
        let animates = popover.animates
        popover.animates = false
        popover.contentSize = size
        popover.animates = animates
    }

    private func start() {
        guard link == nil else { return }
        let link = view.displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        let progress = min(1, max(0, (link.targetTimestamp - startTime) / PopoverState.resizeDuration))
        let height = from + (to - from) * CGFloat(Self.easeInOut(progress))
        setPopoverSize(NSSize(width: contentView.frame.width, height: height.rounded()))
        if progress >= 1 {
            stop()
            apply(NSSize(width: contentView.frame.width, height: to))
        }
    }

    /// The same curve as `PopoverState.resizeAnimation`: cubic Bézier (0.42, 0) (0.58, 1).
    static func easeInOut(_ t: Double) -> Double {
        func bezier(_ s: Double, _ a: Double, _ b: Double) -> Double {
            3 * (1 - s) * (1 - s) * s * a + 3 * (1 - s) * s * s * b + s * s * s
        }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if bezier(mid, 0.42, 0.58) < t { low = mid } else { high = mid }
        }
        return bezier((low + high) / 2, 0, 1)
    }
}

/// Tells its owner when SwiftUI's natural size for the contents changes.
private final class WatchedHostingView<Content: View>: NSHostingView<Content> {
    var onIdealSizeChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        onIdealSizeChange?()
    }
}

/// Lays out from the top down, so the contents stay pinned to the top while the edge moves.
private final class TopDownView: NSView {
    override var isFlipped: Bool { true }
}
