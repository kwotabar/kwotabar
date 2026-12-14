import SwiftUI
import KwotabarCore

/// Things the views can ask the app to do.
@MainActor
protocol AppCommands: AnyObject {
    func openSignIn()
    /// The full details window, scrolled to one service when given.
    func openDetails(_ service: Service?)
    func openSettings()
    func openUsagePage()
    func openCodexUsagePage()
    func openChatGPT()
    func refreshNow()
    func quit()
    /// The three setup steps: services, sign-in, look.
    func openWelcome()
}

/// A rounded panel used for each section.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

struct SectionTitle: View {
    let text: String
    let systemImage: String

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .labelStyle(.titleAndIcon)
    }
}

/// A slim progress bar in the service's colour (Claude orange, ChatGPT black/white); amber/red when a limit is close.
struct UsageBar: View {
    let fraction: Double
    var level: Meter.Level = .normal
    var service: Service = .claude
    var height: CGFloat = 7
    /// What a full bar means, for VoiceOver ("used" or "left").
    var meaning: String = "used"

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.1))
                Capsule().fill(Theme.meterColor(service, level))
                    .frame(width: max(fraction > 0 ? height : 0, geo.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((fraction * 100).rounded())) percent \(meaning)"))
    }
}

/// Small grey text that wraps instead of being cut off.
struct Caption: View {
    let text: String
    var color: Color = .secondary

    init(_ text: String, color: Color = .secondary) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A big dollar figure with "left of $X" beside it.
struct MoneyHeadline: View {
    let amount: String
    let detail: String
    var size: CGFloat = 28

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) { number; detailText }
            VStack(alignment: .leading, spacing: 0) { number; detailText }
        }
    }

    private var number: some View {
        Text(amount)
            .font(.system(size: size, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var detailText: some View {
        Text(detail)
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// Two pieces of caption text side by side, stacking if there's no room.
struct CaptionPair: View {
    let leading: String
    let trailing: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(leading).lineLimit(1)
                Spacer(minLength: 8)
                Text(trailing).lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(leading).fixedSize(horizontal: false, vertical: true)
                Text(trailing).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(.caption)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }
}

/// A full-width row that looks like a menu item.
struct MenuRowButton: View {
    let title: String
    let systemImage: String
    var shortcut: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                    .foregroundStyle(hovering ? Color.white : Color.secondary)
                Text(title)
                Spacer()
                if let shortcut {
                    Text(shortcut).foregroundStyle(hovering ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(hovering ? Color.white : Color.primary)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(hovering ? Theme.accent : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
