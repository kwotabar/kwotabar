import AppKit

/// When Kwotabar is opened straight from its disk image, or from a folder macOS runs it in a
/// hidden temporary copy of, it offers to move itself to Applications. Otherwise it would
/// disappear when the disk image is ejected, and be hard to find again.
@MainActor
enum MoveToApplications {
    enum Place: Equatable {
        /// Running from a mounted disk image, which can be ejected afterwards.
        case diskImage(volume: String)
        /// macOS is running it from a hidden temporary copy (App Translocation), e.g. from Downloads.
        case temporaryCopy
    }

    /// Where Kwotabar is running from, when that isn't a lasting place.
    static func place(of app: URL) -> Place? {
        if app.path.contains("/AppTranslocation/") { return .temporaryCopy }
        guard app.path.hasPrefix("/Volumes/"),
              let values = try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey, .volumeURLKey]),
              values.volumeIsReadOnly == true, let volume = values.volume else { return nil }
        return .diskImage(volume: volume.path)
    }

    /// Asks, and moves Kwotabar if you agree. Returns true when this copy is quitting so the
    /// moved one can start.
    static func offerIfNeeded() -> Bool {
        let here = Bundle.main.bundleURL
        guard here.pathExtension == "app", let place = place(of: here) else { return false }
        let destination = URL(fileURLWithPath: "/Applications").appendingPathComponent(here.lastPathComponent)
        let replacing = FileManager.default.fileExists(atPath: destination.path)

        NSApp.activate()
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "Move Kwotabar to Applications?"
        var detail = place == .temporaryCopy
            ? "Kwotabar isn't in your Applications folder yet. Move it there so it keeps working and is easy to find."
            : "Kwotabar is running from its disk image, so it will disappear when the disk image is ejected. Move it to your Applications folder to keep it."
        if replacing { detail += " This replaces the older Kwotabar in Applications, which goes to the Trash." }
        alert.informativeText = detail
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        do {
            if replacing {
                quitOtherCopies()
                try FileManager.default.trashItem(at: destination, resultingItemURL: nil)
            }
            try FileManager.default.copyItem(at: here, to: destination)
        } catch {
            log.notice("move to Applications failed: \(error.localizedDescription, privacy: .public)")
            let failed = NSAlert()
            failed.messageText = "Kwotabar couldn't be moved"
            failed.informativeText = "Drag Kwotabar to your Applications folder yourself, then open it from there.\n\n\(error.localizedDescription)"
            failed.runModal()
            return false
        }
        log.notice("moved to Applications")

        // Once this copy has quit: eject the disk image, if that's where it ran from, and open the moved copy.
        var volume = ""
        if case .diskImage(let path) = place { volume = path }
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", """
            while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.2; done
            if [ -n "$3" ]; then /usr/bin/hdiutil detach "$3" -quiet || true; fi
            /usr/bin/open "$2"
            """, "kwotabar-move", String(ProcessInfo.processInfo.processIdentifier), destination.path, volume]
        do {
            try helper.run()
        } catch {
            NSWorkspace.shared.open(destination)
        }
        NSApp.terminate(nil)
        return true
    }

    /// Once Kwotabar runs from a lasting place, its install disk image has done its job: eject it,
    /// which also closes the install window left open after dragging Kwotabar to Applications.
    static func ejectInstallDiskImage() {
        let here = Bundle.main.bundleURL
        guard here.pathExtension == "app", place(of: here) == nil, let id = Bundle.main.bundleIdentifier else { return }
        let keys: [URLResourceKey] = [.volumeIsReadOnlyKey]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        for volume in volumes {
            // Only a read-only disk image with Kwotabar in it, never one Kwotabar runs from.
            guard (try? volume.resourceValues(forKeys: Set(keys)))?.volumeIsReadOnly == true,
                  !here.path.hasPrefix(volume.path + "/"),
                  Bundle(url: volume.appendingPathComponent(here.lastPathComponent))?.bundleIdentifier == id else { continue }
            Task.detached {
                do {
                    try NSWorkspace.shared.unmountAndEjectDevice(at: volume)
                    log.notice("ejected the install disk image")
                } catch {
                    log.notice("couldn't eject the install disk image: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// An older Kwotabar still running from Applications would keep its files in use.
    private static func quitOtherCopies() {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        others.forEach { $0.terminate() }
        let deadline = Date().addingTimeInterval(5)
        while others.contains(where: { !$0.isTerminated }) && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }
}
