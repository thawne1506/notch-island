import AppKit
import SwiftUI

/// A picture from a message, large over the whole screen, just under the
/// notch. The ✕, a click beside the picture or Escape closes it; the notch
/// then stays open until a click outside it, or until the pointer comes
/// back to it and the usual hover rules apply again.
@MainActor
final class MessengerPhotoViewer {
    static let shared = MessengerPhotoViewer()

    private var panel: ViewerPanel?
    private weak var vm: DynamicIslandViewModel?
    /// Keeps the notch open while the viewer is up.
    private let autoCloseToken = UUID()

    private init() {}

    func show(_ picture: MessengerMedia, manager: MessagesManager, vm: DynamicIslandViewModel) {
        removePanel()
        self.vm = vm
        vm.setAutoCloseSuppression(true, token: autoCloseToken)

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else { return }
        let panel = ViewerPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = .mainMenu + 2   // the notch is at .mainMenu + 3
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.onCancel = { [weak self] in self?.close() }
        // The picture goes below the open notch, which sits over the viewer.
        let topInset = vm.notchSize.height + 20
        panel.contentView = NSHostingView(rootView: MessengerPhotoViewerView(
            picture: picture,
            topInset: topInset,
            loadFull: { await manager.fullPicture(for: picture.key) },
            dismiss: { [weak self] in self?.close() }
        ))
        panel.setFrame(screen.frame, display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
        self.panel = panel
    }

    /// Closed by the user: the notch stays until a click outside it.
    func close() {
        guard panel != nil else { return }
        removePanel()
        if let vm, vm.notchState == .open { vm.isHeldOpenUntilClick = true }
        vm?.setAutoCloseSuppression(false, token: autoCloseToken)
    }

    /// The notch closed under the viewer.
    func notchClosed() {
        guard panel != nil else { return }
        removePanel()
        vm?.setAutoCloseSuppression(false, token: autoCloseToken)
    }

    private func removePanel() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// Takes the keyboard without bringing the app forward, for Escape.
private final class ViewerPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private struct MessengerPhotoViewerView: View {
    let picture: MessengerMedia
    /// From the top of the screen to below the open notch.
    let topInset: CGFloat
    let loadFull: () async -> Data?
    let dismiss: () -> Void
    @State private var full: NSImage?
    /// The larger copy's file, kept to save it as it came.
    @State private var fullData: Data?
    @State private var saved: URL?
    @State private var saveFailed = false

    var body: some View {
        GeometryReader { geometry in
            let bottomInset: CGFloat = 40
            let bounds = CGSize(width: geometry.size.width * 0.85,
                                height: max(100, geometry.size.height - topInset - bottomInset))
            ZStack {
                Color.black.opacity(0.7)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                photo(in: bounds)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 20)
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 8) {
                            saveButton
                            Button(action: dismiss) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 26))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .help("Close")
                            .accessibilityLabel(Text("Close"))
                        }
                        .padding(10)
                    }
                    // Centred in the space under the notch.
                    .offset(y: (topInset - bottomInset) / 2)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea()
        .task {
            // The message carries a small copy; a larger one replaces it.
            if let data = await loadFull(), let image = NSImage(data: data) {
                full = image
                fullData = data
            }
        }
    }

    /// Saves the picture to Downloads; once saved, shows where.
    @ViewBuilder
    private var saveButton: some View {
        if let saved {
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([saved])
            } label: {
                Label("Saved to Downloads", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help("Show in Finder")
        } else {
            Button {
                Task { await save() }
            } label: {
                Image(systemName: saveFailed ? "exclamationmark.circle.fill" : "arrow.down.circle.fill")
                    .font(.system(size: 26))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, saveFailed ? .orange.opacity(0.8) : .black.opacity(0.6))
            }
            .buttonStyle(.plain)
            .help(saveFailed ? "Couldn't save the picture. Try again." : "Save to Downloads")
            .accessibilityLabel(Text("Save to Downloads"))
        }
    }

    private func save() async {
        var data = fullData ?? picture.data
        if data == nil, let url = picture.url {
            data = try? await URLSession.shared.data(from: url).0
        }
        guard let data,
              let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            saveFailed = true
            return
        }
        let file = MessengerPhotoFile.url(in: downloads, for: data, from: picture.url, at: Date())
        do {
            try data.write(to: file, options: .withoutOverwriting)
            saved = file
            saveFailed = false
        } catch {
            saveFailed = true
        }
    }

    @ViewBuilder
    private func photo(in bounds: CGSize) -> some View {
        if let image = full ?? picture.data.flatMap(NSImage.init(data:)) {
            let size = fitted(image.size, in: bounds)
            ViewerImage(image: image)
                .frame(width: size.width, height: size.height)
        } else if let url = picture.url {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: bounds.width, maxHeight: bounds.height)
        }
    }

    /// As large as fits, small pictures included.
    private func fitted(_ size: NSSize, in bounds: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

/// NSImageView plays a GIF's frames, which SwiftUI's Image doesn't.
private struct ViewerImage: NSViewRepresentable {
    let image: NSImage

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.animates = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.image = image
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if view.image !== image { view.image = image }
    }
}

/// Where a saved picture goes: "Messenger Photo 2026-12-29 at 21.15.03.jpg"
/// in the folder, with a number added when that name is taken.
enum MessengerPhotoFile {
    static func url(in folder: URL, for data: Data, from source: URL?, at date: Date,
                    exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let base = "Messenger Photo \(formatter.string(from: date))"
        let ext = fileExtension(for: data, from: source)
        var candidate = folder.appending(path: "\(base).\(ext)")
        var number = 2
        while exists(candidate) {
            candidate = folder.appending(path: "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    /// From the file's first bytes, else its address, else JPEG.
    static func fileExtension(for data: Data, from source: URL?) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: Array("GIF8".utf8)) { return "gif" }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if bytes.count >= 12, bytes.starts(with: Array("RIFF".utf8)), Array(bytes[8..<12]) == Array("WEBP".utf8) { return "webp" }
        if bytes.count >= 12, Array(bytes[4..<12]) == Array("ftypavif".utf8) { return "avif" }
        if bytes.count >= 12, Array(bytes[4..<8]) == Array("ftyp".utf8) { return "heic" }
        let known = ["jpg", "jpeg", "png", "gif", "webp", "heic", "avif"]
        if let ext = source?.pathExtension.lowercased(), known.contains(ext) { return ext }
        return "jpg"
    }
}
