//
//  ClickUpHomePageSettings.swift
//  DynamicIsland
//
//  Turns the Home tab's ClickUp page on and keeps its API token.
//

import Defaults
import SwiftUI

struct ClickUpHomePageSettings: View {
    @Default(.showClickUpHomePage) private var enabled
    @State private var token = ""
    @State private var hasToken = ClickUpTokenStore.hasToken
    @State private var message: String?
    @State private var showsTokenField = false
    @ObservedObject private var clickup = ClickUpTaskManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Defaults.Toggle(key: .showClickUpHomePage) {
                Text("Show ClickUp page")
            }
            Text("Adds a page of the open ClickUp tasks assigned to you, which you can filter by space and status. Click a task to open it in ClickUp.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if enabled {
                HStack {
                    Text(hasToken ? "Connected to ClickUp" : "Not connected")
                        .foregroundStyle(hasToken ? .primary : .secondary)
                    Spacer()
                    if hasToken {
                        Button("Sign Out") { remove() }
                    } else {
                        Button("Sign in to ClickUp…") { ClickUpSignIn.shared.start() }
                    }
                }
                DisclosureGroup("Use a personal API token instead", isExpanded: $showsTokenField) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            SecureField("Personal API token (pk_…)", text: $token)
                            Button("Save") { save() }
                                .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        Text("Create one in ClickUp › Settings › Apps › API Token. It is stored in the macOS Keychain.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.top, 4)
                }
                if let message {
                    Text(message).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onDisappear { token = "" }
        // Signing in or out from the notch changes the Keychain too.
        .onChange(of: clickup.status) { _, _ in hasToken = ClickUpTokenStore.hasToken }
    }

    private func save() {
        let secret = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return }
        do {
            try ClickUpTokenStore.save(secret)
            token = ""
            hasToken = true
            message = String(localized: "Saved in Keychain. Loading tasks…")
            ClickUpTaskManager.shared.tokenChanged()
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try ClickUpTokenStore.delete()
            token = ""
            hasToken = false
            message = String(localized: "Signed out.")
            ClickUpTaskManager.shared.tokenChanged()
        } catch {
            message = error.localizedDescription
        }
    }
}
