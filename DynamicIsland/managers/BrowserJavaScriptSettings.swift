//
//  BrowserJavaScriptSettings.swift
//  DynamicIsland
//
//  Takes the user to the browser setting that lets Notch Island read and
//  move a Netflix or Disney+ player ("Allow JavaScript from Apple Events"),
//  so the progress bar and 10-second skips work. It only opens the place:
//  turning the setting on stays the user's choice.
//  - Safari: Settings, on the Developer tab, or on Advanced while that tab
//    is hidden ("Show features for web developers" shows it).
//  - Chrome and its kin: the View › Developer menu, opened.
//  Both go through the accessibility API, which the app already uses; without
//  it the browser is only brought forward, and the note says where to look.
//

import AppKit
import ApplicationServices

enum BrowserJavaScriptSettings {
    /// Whether the browser has the setting at all. Dia doesn't: it allows
    /// JavaScript from scripts only when started with a launch flag.
    static func canOpen(bundleIdentifier: String) -> Bool {
        bundleIdentifier != "company.thebrowser.dia"
            && YouTubeRelated.browserKind(for: bundleIdentifier) != nil
    }

    static func open(bundleIdentifier: String, kind: YouTubeRelated.BrowserKind) {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first else { return }
        app.activate()
        guard AXIsProcessTrusted() else { return }
        let pid = app.processIdentifier
        // Pressing a menu can wait until it closes: keep it off the main thread.
        Thread.detachNewThread {
            usleep(300_000)
            let element = AXUIElementCreateApplication(pid)
            switch kind {
            case .safari: openSafariSettings(element)
            case .chromium: openDeveloperMenu(element)
            }
        }
    }

    // MARK: Safari

    private static func openSafariSettings(_ app: AXUIElement) {
        guard let menuBar: AXUIElement = value(app, kAXMenuBarAttribute),
              children(menuBar).count > 1,
              let appMenu = children(children(menuBar)[1]).first,
              // The first item that opens the settings window: "Settings…"
              // ("Preferences…" before macOS 13), ahead of "Settings for
              // This Website…".
              let item = children(appMenu).first(where: {
                  let title: String = value($0, kAXTitleAttribute) ?? ""
                  return title.hasSuffix("…") && (title.hasPrefix("Settings") || title.hasPrefix("Preferences"))
              }) ?? children(appMenu).first(where: { isSettingsShortcut($0) })
        else { return }
        AXUIElementPerformAction(item, kAXPressAction as CFString)

        // The window takes a moment to come up.
        for _ in 0..<10 {
            usleep(150_000)
            if let tab = settingsTab(in: app) {
                AXUIElementPerformAction(tab, kAXPressAction as CFString)
                return
            }
        }
    }

    /// The ⌘, item, whatever the menu's language.
    private static func isSettingsShortcut(_ item: AXUIElement) -> Bool {
        let key: String = value(item, kAXMenuItemCmdCharAttribute) ?? ""
        let modifiers: Int = value(item, kAXMenuItemCmdModifiersAttribute) ?? -1
        return key == "," && modifiers == 0
    }

    /// Developer when shown, otherwise Advanced, which shows it: the last
    /// tab either way, as Safari adds Developer after Advanced.
    private static func settingsTab(in app: AXUIElement) -> AXUIElement? {
        let windows: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        for window in windows {
            guard let toolbar = children(window).first(where: { role($0) == kAXToolbarRole }) else { continue }
            let tabs = children(toolbar).filter { role($0) == kAXButtonRole }
            // Browser windows' toolbars carry named buttons with ids; the
            // settings window's tabs have titles and no ids.
            guard tabs.count >= 5, tabs.allSatisfy({ (value($0, kAXIdentifierAttribute) as String?)?.isEmpty ?? true }) else { continue }
            let titled = { (name: String) in tabs.first { (value($0, kAXTitleAttribute) as String?) == name } }
            return titled("Developer") ?? titled("Advanced") ?? tabs.last
        }
        return nil
    }

    // MARK: Chrome and its kin

    /// Opens View, then its Developer submenu, where the item is.
    private static func openDeveloperMenu(_ app: AXUIElement) {
        guard let menuBar: AXUIElement = value(app, kAXMenuBarAttribute) else { return }
        let items = children(menuBar)
        guard let view = items.first(where: { (value($0, kAXTitleAttribute) as String?) == "View" })
                ?? (items.count > 4 ? items[4] : nil) else { return }
        AXUIElementPerformAction(view, kAXPressAction as CFString)
        usleep(250_000)
        guard let menu = children(view).first,
              let developer = children(menu).first(where: {
                  ((value($0, kAXTitleAttribute) as String?) ?? "").hasPrefix("Developer")
              }) else { return }
        AXUIElementSetAttributeValue(developer, kAXSelectedAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(developer, kAXPressAction as CFString)
    }

    // MARK: Accessibility helpers

    private static func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var result: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result as? T
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) ?? []
    }

    private static func role(_ element: AXUIElement) -> String? {
        value(element, kAXRoleAttribute)
    }
}
