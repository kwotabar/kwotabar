// Draws the picture behind the Kwotabar install window (the disk image): black, with a green
// arrow from where Kwotabar sits to where the Applications folder sits, and the two install steps.
// Writes Resources/dmg-background.tiff, with normal and Retina sizes in one file.
// Run from the project folder:  swift Tools/make-dmg-background.swift
// build.sh places the icons to match: Kwotabar at (160, 175), Applications at (480, 175).
import AppKit
import SwiftUI

let size = CGSize(width: 640, height: 400)
let green = Color(red: 0x34 / 255, green: 0xC7 / 255, blue: 0x59 / 255)

struct Background: View {
    var body: some View {
        ZStack {
            Color(red: 0x10 / 255, green: 0x10 / 255, blue: 0x10 / 255)
            // The arrow, between the two icons (each 128 points wide, centred at x 160 and 480).
            Path { p in
                p.move(to: CGPoint(x: 252, y: 175)); p.addLine(to: CGPoint(x: 378, y: 175))
            }
            .stroke(green, style: StrokeStyle(lineWidth: 5, lineCap: .round, dash: [2, 12]))
            Path { p in
                p.move(to: CGPoint(x: 372, y: 161)); p.addLine(to: CGPoint(x: 390, y: 175)); p.addLine(to: CGPoint(x: 372, y: 189))
            }
            .stroke(green, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            // Finder writes the names under the icons itself: dark in light mode, white in dark mode.
            // A mid-grey pill behind each name keeps it readable either way.
            Capsule().fill(Color(white: 0.53)).frame(width: 86, height: 22).position(x: 160, y: 259)
            Capsule().fill(Color(white: 0.53)).frame(width: 104, height: 22).position(x: 480, y: 259)
            // The two steps, so it's clear what comes after the drag.
            VStack(alignment: .leading, spacing: 11) {
                step(1, "Drag Kwotabar to Applications")
                step(2, "Open Kwotabar from your Applications folder")
            }
            .position(x: size.width / 2, y: 330)
        }
        .frame(width: size.width, height: size.height)
    }
}

func step(_ number: Int, _ text: String) -> some View {
    HStack(spacing: 10) {
        Text("\(number)")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Color.black)
            .frame(width: 22, height: 22)
            .background(Circle().fill(green))
        Text(text)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.88))
    }
}

func png(scale: CGFloat) -> Data {
    MainActor.assumeIsolated {
        let renderer = ImageRenderer(content: Background())
        renderer.scale = scale
        let rep = NSBitmapImageRep(cgImage: renderer.cgImage!)
        rep.size = size
        return rep.representation(using: .png, properties: [:])!
    }
}

let temp = FileManager.default.temporaryDirectory
let one = temp.appendingPathComponent("dmg-background.png")
let two = temp.appendingPathComponent("dmg-background@2x.png")
try png(scale: 1).write(to: one)
try png(scale: 2).write(to: two)

// Combine both sizes into one file, so Retina screens get the sharp one.
let tiffutil = Process()
tiffutil.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
tiffutil.arguments = ["-cathidpicheck", one.path, two.path, "-out", "Resources/dmg-background.tiff"]
try tiffutil.run()
tiffutil.waitUntilExit()
guard tiffutil.terminationStatus == 0 else { fatalError("tiffutil failed") }
print("Wrote Resources/dmg-background.tiff")
