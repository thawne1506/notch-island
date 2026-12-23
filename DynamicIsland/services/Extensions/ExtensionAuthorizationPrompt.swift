import AppKit

/// Asks the user before an app may put its own content on the notch.
///
/// Apps used to be approved the moment they asked, over RPC and XPC alike, so
/// any local process (or, over the WebSocket port, a web page) could show
/// whatever it liked on the notch and the lock screen. The bundle identifier
/// shown here is the one the caller claims, which RPC can't verify; the
/// alert says so.
@MainActor
enum ExtensionAuthorizationPrompt {
    /// Bundle identifiers with an alert already up or queued, so a caller that
    /// asks again while it waits doesn't stack a second one.
    private static var pending = Set<String>()

    /// Shows the alert unless one for `bundleIdentifier` is already up, and
    /// calls `completion` with the user's answer. Returns false, without
    /// calling `completion`, when an alert for that app is already waiting:
    /// the first request's answer applies.
    @discardableResult
    static func ask(bundleIdentifier: String, appName: String?, verified: Bool, completion: @escaping (Bool) -> Void) -> Bool {
        guard pending.insert(bundleIdentifier).inserted else { return false }

        // Out of the caller's stack: the request arrives inside a network or
        // XPC callback, and a modal alert there would hold it open.
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = .warning
            let name = appName.flatMap { $0.isEmpty ? nil : $0 } ?? bundleIdentifier
            alert.messageText = String(localized: "Allow “\(name)” to show content in Notch Island?")
            alert.informativeText = verified
                ? String(localized: "It will be able to show live activities and widgets in the notch and on the lock screen. You can change this in Settings › Extensions.")
                : String(localized: "An app on this Mac that calls itself “\(bundleIdentifier)” wants to show live activities and widgets in the notch and on the lock screen. Notch Island can't confirm which app it really is. Only allow it if you just started something that uses Notch Island.")
            alert.addButton(withTitle: String(localized: "Don’t Allow"))
            alert.addButton(withTitle: String(localized: "Allow"))

            NSApp.activate(ignoringOtherApps: true)
            let allowed = alert.runModal() == .alertSecondButtonReturn
            pending.remove(bundleIdentifier)
            completion(allowed)
        }
        return true
    }
}
