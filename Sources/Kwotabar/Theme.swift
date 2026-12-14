import AppKit
import SwiftUI
import KwotabarCore

enum Theme {
    /// Kwotabar's own colour, for its buttons, switches and tick marks: the green of the app icon's meter leg
    /// (#34C759 in light mode). Claude's numbers use `claude` and ChatGPT's use black/white, so colour always says whose usage it is.
    static let accent = Color(nsColor: .systemGreen)
    static let nsAccent = NSColor.systemGreen
    /// Claude's orange (from the Claude app icon), used for Claude's logo and meters.
    static let claude = Color(red: 0xE2 / 255, green: 0x64 / 255, blue: 0x3C / 255)
    static let amber = Color(nsColor: .systemOrange)
    static let critical = Color(nsColor: .systemRed)
    static let good = Color(nsColor: .systemGreen)


    /// Calm product colours for the weekly breakdown (no red: red is only for warnings).
    static func productColor(_ key: String, index: Int) -> Color {
        switch key {
        case "claude_code": return claude
        case "chat": return Color(red: 0x5B / 255, green: 0x7D / 255, blue: 0xB1 / 255)
        case "cowork": return Color(red: 0x6A / 255, green: 0x9E / 255, blue: 0x7F / 255)
        case "claude_duet": return Color(red: 0xA8 / 255, green: 0x86 / 255, blue: 0xC0 / 255)
        case "other": return Color(red: 0x9A / 255, green: 0x9A / 255, blue: 0x9A / 255)
        default:
            let extras = [Color(red: 0xD9 / 255, green: 0xA0 / 255, blue: 0x66 / 255),
                          Color(red: 0x7F / 255, green: 0xA7 / 255, blue: 0xA3 / 255),
                          Color(red: 0x8C / 255, green: 0x8F / 255, blue: 0xC8 / 255)]
            return extras[index % extras.count]
        }
    }

    static let productOrder = ["claude_code", "chat", "cowork", "claude_duet", "other"]

    static func productName(_ key: String) -> String {
        switch key {
        case "claude_code": return "Claude Code"
        case "chat": return "Chats"
        case "cowork": return "Cowork"
        case "claude_duet": return "Claude Duet"
        case "other": return "Other"
        default: return key.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        }
    }
}

/// Pages opened in the default browser.
enum Links {
    static let usagePage = URL(string: "https://claude.ai/settings/usage")!
    static let login = URL(string: "https://claude.ai/login")!
    static let codexUsagePage = URL(string: "https://chatgpt.com/codex/settings/usage")!
}
