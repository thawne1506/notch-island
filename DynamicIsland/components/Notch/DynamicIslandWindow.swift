/*
 * Atoll (DynamicIsland)
 * Copyright (C) 2024-2026 Atoll Contributors
 *
 * Originally from boring.notch project
 * Modified and adapted for Atoll (DynamicIsland)
 * See NOTICE for details.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program. If not, see <https://www.gnu.org/licenses/>.
 */

import Cocoa
import Defaults

class DynamicIslandWindow: NSPanel {
    static let pinnedCollectionBehavior: NSWindow.CollectionBehavior = [
        .fullScreenAuxiliary,
        .canJoinAllSpaces,
        .ignoresCycle,
        .stationary,
    ]

    override init(
        contentRect: NSRect,
        styleMask: NSWindow.StyleMask,
        backing: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(
            contentRect: contentRect,
            styleMask: styleMask,
            backing: backing,
            defer: flag
        )
        
        isFloatingPanel = true
        hidesOnDeactivate = false
        isOpaque = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        backgroundColor = .clear
        isMovable = false
        
        collectionBehavior = Self.pinnedCollectionBehavior
        
        isReleasedWhenClosed = false
        level = .mainMenu + 3
        hasShadow = false

        ScreenCaptureVisibilityManager.shared.register(self, scope: .entireInterface)
    }
    
    /// The notch's view model, so closing it can tell whether this window holds the keyboard.
    weak var notchViewModel: DynamicIslandViewModel?

    /// Only tabs that take keyboard input make the notch key (#386). Becoming key takes
    /// the keyboard from the frontmost app, and in a full-screen Space that left the
    /// app's title bar and the menu bar showing after the notch closed.
    override var canBecomeKey: Bool {
        notchTabTakesKeyboardInput(
            DynamicIslandViewCoordinator.shared.currentView,
            arrowKeySeekEnabled: Defaults[.arrowKeySeekEnabled]
        )
    }
    
    override var canBecomeMain: Bool {
        true
    }

    // MARK: Frame ownership

    /// Set while AppDelegate places or sizes the notch. Only those changes may
    /// change the window's size.
    private(set) var isApplyingManagedFrame = false

    /// Sizes and places the window. The only way its size may change.
    func applyManagedFrame(_ frame: NSRect, display: Bool) {
        isApplyingManagedFrame = true
        defer { isApplyingManagedFrame = false }
        super.setFrame(frame, display: display)
    }

    /// The hosting view can resize the window from its own layout pass
    /// (`NSHostingView.updateAnimatedWindowSize` in `windowDidLayout`), even with
    /// `sizingOptions = []`. Each resize asks for another layout, which resized
    /// the window again: it grew past 10,000 points until AppKit hit its
    /// update-constraints limit and ended the app (seen after using the Camera
    /// tab). AppDelegate alone decides the notch's size, so any other size
    /// change is refused. A move that keeps the size is still allowed.
    private func allowsFrameChange(to frame: NSRect) -> Bool {
        isApplyingManagedFrame || !isVisible || frame.size == self.frame.size
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        guard allowsFrameChange(to: frameRect) else { return }
        super.setFrame(frameRect, display: flag)
    }

    override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
        guard allowsFrameChange(to: frameRect) else { return }
        super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
    }

    override func setContentSize(_ size: NSSize) {
        guard isApplyingManagedFrame || !isVisible else { return }
        super.setContentSize(size)
    }
}

/// Whether a notch tab needs the keyboard: text fields, the terminal, the shelf's
/// Delete and ⌘A, the timer's rename field, extension content, and the home view's
/// arrow-key seeking when that option is on.
func notchTabTakesKeyboardInput(_ view: NotchViews, arrowKeySeekEnabled: Bool) -> Bool {
    switch view {
    case .terminal, .notes, .clipboard, .shelf, .timer, .messages, .extensionExperience:
        return true
    case .home:
        return arrowKeySeekEnabled
    case .stats, .llmUsage, .colorPicker, .camera:
        return false
    }
}
