// Draws Kwotabar's app icon (the "K mark": a white K whose lower leg is a green meter, on black)
// at every size macOS needs, and writes Resources/AppIcon.icns.
// Run from the project folder:  swift Tools/make-icon.swift
import AppKit
import SwiftUI

/// The icon on Apple's 1024-point grid: an 824-point rounded square in the middle.
struct KMark: View {
    var body: some View {
        // The design was drawn on a 110-point square; scale it up to 824.
        let s: CGFloat = 824 / 110
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 100 + x * s, y: 100 + y * s) }
        let stroke = StrokeStyle(lineWidth: 12 * s, lineCap: .round)
        return ZStack {
            RoundedRectangle(cornerRadius: 185.4, style: .continuous)
                .fill(Color(red: 0x16 / 255, green: 0x16 / 255, blue: 0x16 / 255))
                .frame(width: 824, height: 824)
            // A faint light edge, so the black icon doesn't disappear on a dark Dock.
            RoundedRectangle(cornerRadius: 185.4, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 4)
                .frame(width: 824, height: 824)
            Path { path in
                path.move(to: p(40, 27)); path.addLine(to: p(40, 83))
                path.move(to: p(44, 58)); path.addLine(to: p(72, 27))
            }
            .stroke(Color.white, style: stroke)
            Path { path in
                path.move(to: p(51, 53)); path.addLine(to: p(74, 83))
            }
            .stroke(Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255), style: stroke)
        }
        .frame(width: 1024, height: 1024)
    }
}

let out = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

MainActor.assumeIsolated {
    for (points, name) in [(16, "16x16"), (32, "32x32"), (128, "128x128"), (256, "256x256"), (512, "512x512")] {
        for density in [1, 2] {
            let pixels = CGFloat(points * density)
            let renderer = ImageRenderer(content: KMark())
            renderer.scale = pixels / 1024
            guard let cg = renderer.cgImage else { fatalError("couldn't draw \(name)") }
            let rep = NSBitmapImageRep(cgImage: cg)
            let file = out.appendingPathComponent("icon_\(name)\(density == 2 ? "@2x" : "").png")
            try! rep.representation(using: .png, properties: [:])!.write(to: file)
        }
    }
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", out.path, "-o", "Resources/AppIcon.icns"]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
print("wrote Resources/AppIcon.icns")
