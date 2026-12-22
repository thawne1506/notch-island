//
//  ApplicationsFolderMover.swift
//  DynamicIsland
//
//  Offers to move the app into /Applications when it runs from anywhere else.
//
//  An app opened straight from Downloads runs from a read-only copy macOS
//  makes for it ("App Translocation"), and Sparkle refuses to update it there
//  ("can't be updated if it's running from the location it was downloaded
//  to"). Moving it once, at first launch, makes every later update work.
//

import AppKit
import Darwin

enum ApplicationsFolderMover {
    /// Why the offer is being made, which changes its wording.
    enum Reason {
        /// At launch.
        case launch
        /// An update was found, and can't install from where the app runs.
        case update(version: String)
    }

    /// Whether the app runs where it can't update itself.
    static var needsMove: Bool {
        shouldOffer && !isInsideApplicationsFolder(Bundle.main.bundleURL)
    }

    /// Asks to move the app into Applications when it runs anywhere else.
    /// Returns only when the app stays put: after a move it quits and reopens
    /// from Applications.
    static func offerIfNeeded(reason: Reason = .launch) {
        guard needsMove else { return }
        let source = Bundle.main.bundleURL

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        switch reason {
        case .launch:
            alert.messageText = "Move Notch Island to the Applications folder?"
            alert.informativeText = "Notch Island can only update itself from the Applications folder. It will move there and open again."
        case .update(let version):
            alert.messageText = "Move Notch Island to Applications to update?"
            alert.informativeText = "Notch Island \(version) is available, but it can only be installed from the Applications folder. Notch Island will move there and open again; then install the update."
        }
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let destination = destinationFolderURL.appendingPathComponent(source.lastPathComponent)
        do {
            try install(from: source, to: destination)
        } catch {
            showManualMoveHelp(source: originalURL(of: source), error: error)
            return
        }

        // The downloaded copy is no longer needed. It may sit on a disk image
        // or somewhere read-only; then it simply stays.
        let original = originalURL(of: source)
        if original.standardizedFileURL != destination.standardizedFileURL {
            try? FileManager.default.trashItem(at: original, resultingItemURL: nil)
        }
        relaunch(at: destination)
    }

    // MARK: - Conditions

    private static var shouldOffer: Bool {
        if AppRuntimeEnvironment.isUITesting { return false }
        #if DEBUG
        // Debug builds run from DerivedData; only offer when testing this flow.
        return ProcessInfo.processInfo.environment["NOTCH_ISLAND_TEST_MOVE_DESTINATION"] != nil
        #else
        return true
        #endif
    }

    private static var destinationFolderURL: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["NOTCH_ISLAND_TEST_MOVE_DESTINATION"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return URL(fileURLWithPath: "/Applications", isDirectory: true)
    }

    private static func isInsideApplicationsFolder(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let folders = [
            destinationFolderURL.resolvingSymlinksInPath().path,
            "/Applications",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
        ]
        return folders.contains { path.hasPrefix($0 + "/") }
    }

    // MARK: - Moving

    private static func install(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        // An older copy already in Applications goes to the Trash, not away for good.
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.trashItem(at: destination, resultingItemURL: nil)
        }
        try fileManager.copyItem(at: source, to: destination)
        // Copied from a download, the bundle keeps its quarantine flag, and
        // macOS would translocate it again on the next launch.
        let xattr = Process()
        xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        xattr.arguments = ["-dr", "com.apple.quarantine", destination.path]
        try? xattr.run()
        xattr.waitUntilExit()
    }

    /// Opens the moved copy once this process has quit.
    private static func relaunch(at destination: URL) {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$1\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", destination.path]
        do {
            try process.run()
        } catch {
            NSWorkspace.shared.open(destination)
        }
        NSApp.terminate(nil)
    }

    private static func showManualMoveHelp(source: URL, error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't move Notch Island"
        alert.informativeText = "Quit Notch Island, drag it into the Applications folder in Finder, and open it from there.\n\n\(error.localizedDescription)"
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([source])
        }
    }

    // MARK: - App Translocation

    /// Where the user actually put the app, when macOS runs it from a
    /// translocated copy (Security's SecTranslocate API, looked up at run time).
    private static func originalURL(of url: URL) -> URL {
        typealias IsTranslocated = @convention(c) (CFURL, UnsafeMutablePointer<Bool>, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Bool
        typealias OriginalPath = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?

        guard let security = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY) else { return url }
        defer { dlclose(security) }
        guard let isSymbol = dlsym(security, "SecTranslocateIsTranslocatedURL"),
              let originalSymbol = dlsym(security, "SecTranslocateCreateOriginalPathForURL")
        else { return url }

        let isTranslocated = unsafeBitCast(isSymbol, to: IsTranslocated.self)
        let originalPath = unsafeBitCast(originalSymbol, to: OriginalPath.self)
        var translocated = false
        guard isTranslocated(url as CFURL, &translocated, nil), translocated,
              let original = originalPath(url as CFURL, nil)?.takeRetainedValue()
        else { return url }
        return original as URL
    }
}
