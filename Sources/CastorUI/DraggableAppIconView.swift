import AppKit
import SwiftUI

public enum CastorIconLoader {
    public static func loadNSImage(preferredFileURL: URL? = nil) -> NSImage {
        var candidates: [URL] = []

        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("AppIcon.icns", isDirectory: false))
            candidates.append(resURL.appendingPathComponent("castor-icon-squircle.png", isDirectory: false))
        }

        if let execURL = Bundle.main.executableURL {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            let resDir = contentsDir.appendingPathComponent("Resources", isDirectory: true)
            candidates.append(resDir.appendingPathComponent("AppIcon.icns", isDirectory: false))
            candidates.append(resDir.appendingPathComponent("castor-icon-squircle.png", isDirectory: false))
        }

        // Dev fallback: walk up from CWD or executable dir to find assets/castor-icon-squircle.png.
        let searchRoots = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
            Bundle.main.executableURL?.deletingLastPathComponent(),
        ].compactMap { $0 }

        for root in searchRoots {
            var cursor = root.standardizedFileURL
            for _ in 0..<5 {
                let assetsDir = cursor.appendingPathComponent("assets", isDirectory: true)
                candidates.append(assetsDir.appendingPathComponent("castor-icon-squircle.png", isDirectory: false))
                candidates.append(assetsDir.appendingPathComponent("AppIcon.icns", isDirectory: false))
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }
        }

        for url in candidates where FileManager.default.fileExists(atPath: url.path) {
            if let img = NSImage(contentsOf: url) {
                img.size = NSSize(width: 128, height: 128)
                return img
            }
        }

        if let preferredFileURL, FileManager.default.fileExists(atPath: preferredFileURL.path) {
            return NSWorkspace.shared.icon(forFile: preferredFileURL.path)
        }
        return NSWorkspace.shared.icon(forFile: "/Applications/Gemini.app")
    }
}

public struct DraggableAppIconView: NSViewRepresentable {
    public let appURL: URL
    public let size: CGFloat
    @Binding public var isDragging: Bool

    public init(appURL: URL, size: CGFloat = 84, isDragging: Binding<Bool>) {
        self.appURL = appURL
        self.size = size
        self._isDragging = isDragging
    }

    public func makeNSView(context: Context) -> DraggableAppNSView {
        let view = DraggableAppNSView(appURL: appURL, iconSize: size)
        view.onDraggingChanged = { dragging in
            DispatchQueue.main.async {
                isDragging = dragging
            }
        }
        return view
    }

    public func updateNSView(_ nsView: DraggableAppNSView, context: Context) {
        if nsView.appURL != appURL {
            nsView.appURL = appURL
        }
        if nsView.iconSize != size {
            nsView.iconSize = size
        }
        nsView.onDraggingChanged = { dragging in
            DispatchQueue.main.async {
                isDragging = dragging
            }
        }
    }
}

public final class DraggableAppNSView: NSView, NSDraggingSource {
    public var appURL: URL
    public var iconSize: CGFloat {
        didSet { needsDisplay = true }
    }
    public var onDraggingChanged: ((Bool) -> Void)?

    private var iconImage: NSImage
    private var mouseDownPoint: NSPoint?
    private var isDraggingNow = false

    public init(appURL: URL, iconSize: CGFloat) {
        self.appURL = appURL
        self.iconSize = iconSize
        self.iconImage = CastorIconLoader.loadNSImage(preferredFileURL: appURL)
        super.init(frame: NSRect(x: 0, y: 0, width: iconSize, height: iconSize))
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var mouseDownCanMoveWindow: Bool {
        false
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: iconSize, height: iconSize)
    }

    private var iconDrawRect: NSRect {
        let side = min(iconSize, bounds.width, bounds.height)
        return NSRect(
            x: (bounds.width - side) * 0.5,
            y: (bounds.height - side) * 0.5,
            width: side,
            height: side
        )
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDraggingNow ? .closedHand : .openHand)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        iconImage.draw(
            in: iconDrawRect,
            from: .zero,
            operation: .sourceOver,
            fraction: isDraggingNow ? 0.68 : 1.0
        )
    }

    public override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !isDraggingNow, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        let distance = hypot(current.x - start.x, current.y - start.y)
        guard distance >= 3.0 else { return }

        let targetRect = iconDrawRect
        let dragImage = NSImage(size: targetRect.size)
        dragImage.lockFocus()
        iconImage.draw(
            in: NSRect(origin: .zero, size: targetRect.size),
            from: .zero,
            operation: .sourceOver,
            fraction: 0.92
        )
        dragImage.unlockFocus()

        let draggingItem = NSDraggingItem(pasteboardWriter: appURL.standardizedFileURL as NSURL)
        draggingItem.setDraggingFrame(targetRect, contents: dragImage)

        isDraggingNow = true
        onDraggingChanged?(true)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true

        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    public override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return [.copy, .link, .generic]
        case .withinApplication:
            return .copy
        @unknown default:
            return .copy
        }
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        isDraggingNow = false
        mouseDownPoint = nil
        onDraggingChanged?(false)
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }
}
