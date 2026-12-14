import AppKit
import SwiftUI
import KwotabarCore

/// The Claude and ChatGPT logos, read from those apps when they're installed. Nothing is copied
/// into Kwotabar, so the logos always match the apps. If an app is missing, a plain shape is used.
@MainActor
enum Logos {
    /// Claude's orange, taken from the Claude app icon.
    static let claudeOrange = NSColor(srgbRed: 0xE2 / 255, green: 0x64 / 255, blue: 0x3C / 255, alpha: 1)

    static var claudeApp: URL? {
        app(ids: ["com.anthropic.claudefordesktop"], paths: ["/Applications/Claude.app"])
    }

    static var chatGPTApp: URL? {
        app(ids: ["com.openai.codex", "com.openai.chat"], paths: ["/Applications/ChatGPT.app"])
    }

    /// The small one-colour marks each app uses in the menu bar.
    static let claudeMark: NSImage? = mark(in: claudeApp, named: "TrayIconTemplate")
    static let chatGPTMark: NSImage? = mark(in: chatGPTApp, named: "chatgptTemplate")

    /// The full-colour app icons.
    static let claudeIcon: NSImage? = claudeApp.map { NSWorkspace.shared.icon(forFile: $0.path) }
    static let chatGPTIcon: NSImage? = chatGPTApp.map { NSWorkspace.shared.icon(forFile: $0.path) }

    static func mark(_ service: Service) -> NSImage? { service == .claude ? claudeMark : chatGPTMark }
    static func icon(_ service: Service) -> NSImage? { service == .claude ? claudeIcon : chatGPTIcon }

    private static func app(ids: [String], paths: [String]) -> URL? {
        for id in ids {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        return paths.first { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    private static func mark(in app: URL?, named name: String) -> NSImage? {
        // Loading through the app's bundle picks up its sharp @2x and @3x versions too.
        guard let app, let image = Bundle(url: app)?.image(forResource: name) else { return nil }
        image.isTemplate = true
        return image
    }
}

/// A service's one-colour mark: Claude's spark in orange, ChatGPT's knot in black or white.
struct LogoMark: View {
    let service: Service
    var size: CGFloat = 16
    /// Leave empty for the usual colour.
    var color: Color?

    var body: some View {
        let tint = color ?? (service == .claude ? Theme.claude : Color.primary)
        Group {
            if let image = Logos.mark(service) {
                Image(nsImage: image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if service == .claude {
                Circle().strokeBorder(lineWidth: max(1.5, size / 7))
            } else {
                RoundedRectangle(cornerRadius: size / 4, style: .continuous).strokeBorder(lineWidth: max(1.5, size / 7))
            }
        }
        .foregroundStyle(tint)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A service's full-colour app icon (Claude's orange square, ChatGPT's white square), or its mark if
/// the app isn't installed. `size` is the visible square: macOS app icons have a clear margin around them.
struct AppIcon: View {
    let service: Service
    var size: CGFloat = 20

    var body: some View {
        if let image = Logos.icon(service) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size * 1.22, height: size * 1.22)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            LogoMark(service: service, size: size * 0.85).frame(width: size, height: size)
        }
    }
}
