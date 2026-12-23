//
//  ClickUpOAuth.swift
//  DynamicIsland
//
//  "Sign in to ClickUp": ClickUp's OAuth page in a small web window. The
//  window catches the redirect back with its code before it loads, trades
//  the code for an access token and keeps that in the Keychain.
//
//  Without an OAuth app configured, the same window opens ClickUp's own
//  Settings › Apps page instead: once signed in, the user generates their
//  personal API token there and the window picks it up from the page.
//
//  The OAuth app's credentials live in ClickUpOAuth.plist beside this
//  target's sources. That file is ignored by git; copy
//  ClickUpOAuth.example.plist from the repository root to create it.
//

import AppKit
import Foundation
import WebKit

struct ClickUpOAuthConfig {
    let clientID: String
    let clientSecret: String
    let redirectURI: String

    /// From ClickUpOAuth.plist in the app bundle; nil when it is missing or
    /// still holds the example's placeholders.
    static let current: ClickUpOAuthConfig? = {
        guard let url = Bundle.main.url(forResource: "ClickUpOAuth", withExtension: "plist"),
              let values = NSDictionary(contentsOf: url) as? [String: String],
              let id = values["ClientID"], let secret = values["ClientSecret"],
              !id.isEmpty, !secret.isEmpty, !id.hasPrefix("YOUR_") else { return nil }
        return ClickUpOAuthConfig(
            clientID: id,
            clientSecret: secret,
            redirectURI: values["RedirectURI"].flatMap { $0.isEmpty ? nil : $0 } ?? "https://localhost/clickup-callback"
        )
    }()
}

@MainActor
final class ClickUpSignIn: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate, WKScriptMessageHandler {
    static let shared = ClickUpSignIn()

    private var window: NSWindow?
    /// The "Continue with Google" popup, while it is open.
    private var popup: NSWindow?

    /// Safari's user agent. Google refuses to sign in inside web views it
    /// recognises as embedded; the window is a plain browser as far as the
    /// sign-in pages are concerned.
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
    private var state = ""

    private static let tokenMessage = "clickupToken"

    /// Whether a frame belongs to ClickUp: https on clickup.com or a subdomain.
    static func isClickUpOrigin(_ origin: WKSecurityOrigin) -> Bool {
        isClickUpOrigin(scheme: origin.protocol, host: origin.host)
    }

    nonisolated static func isClickUpOrigin(scheme: String, host: String) -> Bool {
        let host = host.lowercased()
        return scheme == "https" && (host == "clickup.com" || host.hasSuffix(".clickup.com"))
    }

    /// Finds a personal API token anywhere on the page, in text or in a
    /// field, and hands it to the app. ClickUp's settings are a single-page
    /// app, so it keeps looking as the page changes.
    private static let tokenScript = """
    (function () {
      const pattern = /pk_[0-9]+_[A-Z0-9]{20,}/;
      setInterval(function () {
        const values = [document.body ? document.body.innerText : ""];
        document.querySelectorAll("input, textarea").forEach(function (field) { values.push(field.value || ""); });
        for (const value of values) {
          const match = value.match(pattern);
          if (match) { window.webkit.messageHandlers.clickupToken.postMessage(match[0]); return; }
        }
      }, 800);
    })();
    """

    /// Opens the sign-in window, or brings it forward if it is already open.
    func start() {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // A fresh, non-persistent store: nothing from this window stays behind
        // but the token.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let start: URL
        let title: String
        if let config = ClickUpOAuthConfig.current {
            state = UUID().uuidString
            var components = URLComponents(string: "https://app.clickup.com/api")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: config.clientID),
                URLQueryItem(name: "redirect_uri", value: config.redirectURI),
                URLQueryItem(name: "state", value: state),
            ]
            start = components.url!
            title = String(localized: "Sign in to ClickUp")
        } else {
            configuration.userContentController.add(self, name: Self.tokenMessage)
            configuration.userContentController.addUserScript(
                WKUserScript(source: Self.tokenScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
            )
            start = URL(string: "https://app.clickup.com/settings/apps")!
            title = String(localized: "Sign in to ClickUp, then click Create token under API tokens")
        }
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 720), configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.customUserAgent = Self.userAgent
        webView.load(URLRequest(url: start))

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 720),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.contentView = webView
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.level = .floating
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func signOut() {
        try? ClickUpTokenStore.delete()
        ClickUpTaskManager.shared.tokenChanged()
    }

    // MARK: WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard let config = ClickUpOAuthConfig.current,
              let url = navigationAction.request.url,
              url.absoluteString.hasPrefix(config.redirectURI) else {
            decisionHandler(.allow)
            return
        }
        // The redirect back: never load it, just read its code.
        decisionHandler(.cancel)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let code = items.first { $0.name == "code" }?.value
        let returnedState = items.first { $0.name == "state" }?.value
        close()
        // The state must come back unchanged: a reply without it could be a
        // code from someone else's sign-in, planted to link their account.
        guard let code, let returnedState, returnedState == state else { return }
        Task { await exchange(code: code, config: config) }
    }

    // MARK: WKUIDelegate

    /// Sign-in with Google (or SSO) opens a popup that reports back to the
    /// page that opened it: give it a window of its own.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        popup?.close()
        let size = NSSize(
            width: windowFeatures.width?.doubleValue ?? 500,
            height: windowFeatures.height?.doubleValue ?? 640
        )
        let child = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        child.uiDelegate = self
        child.customUserAgent = Self.userAgent

        let popup = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        popup.title = String(localized: "Sign in to ClickUp")
        popup.contentView = child
        popup.isReleasedWhenClosed = false
        popup.level = .floating
        popup.center()
        popup.makeKeyAndOrderFront(nil)
        self.popup = popup
        return child
    }

    /// The popup closed itself (window.close()) once signed in.
    func webViewDidClose(_ webView: WKWebView) {
        if let popup, popup.contentView === webView {
            popup.close()
            self.popup = nil
        }
    }

    // MARK: WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        // Only from ClickUp itself: the script runs in every frame (the token
        // field may sit in one), so an embedded third-party frame could
        // otherwise hand over a token of its choosing.
        guard message.name == Self.tokenMessage, window != nil,
              Self.isClickUpOrigin(message.frameInfo.securityOrigin),
              let token = message.body as? String, token.hasPrefix("pk_") else { return }
        close()
        do {
            try ClickUpTokenStore.save(token)
            ClickUpTaskManager.shared.tokenChanged()
        } catch {
            ClickUpTaskManager.shared.signInFailed(error.localizedDescription)
        }
    }

    func windowWillClose(_ notification: Notification) {
        popup?.close()
        popup = nil
        detach()
        window = nil
    }

    private func close() {
        popup?.close()
        popup = nil
        detach()
        window?.close()
        window = nil
    }

    /// The content controller holds on to its message handler: let go of it.
    private func detach() {
        (window?.contentView as? WKWebView)?.configuration.userContentController
            .removeScriptMessageHandler(forName: Self.tokenMessage)
    }

    // MARK: Token

    private func exchange(code: String, config: ClickUpOAuthConfig) async {
        var components = URLComponents(string: "https://api.clickup.com/api/v2/oauth/token")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "client_secret", value: config.clientSecret),
            URLQueryItem(name: "code", value: code),
        ]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.userAuthenticationRequired) }
            struct TokenResponse: Decodable { let access_token: String }
            let token = try JSONDecoder().decode(TokenResponse.self, from: data).access_token
            try ClickUpTokenStore.save(token)
            ClickUpTaskManager.shared.tokenChanged()
        } catch {
            ClickUpTaskManager.shared.signInFailed(error.localizedDescription)
        }
    }
}
