import AppKit
import SwiftUI

public enum CastorIconLoader {
    @MainActor private static var imageCache: [String: NSImage] = [:]

    @MainActor
    public static func loadNSImage(preferredFileURL: URL? = nil) -> NSImage {
        let cacheKey = preferredFileURL?.standardizedFileURL.path ?? "__default__"
        if let cached = imageCache[cacheKey] {
            return cached
        }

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
                imageCache[cacheKey] = img
                return img
            }
        }

        if let preferredFileURL, FileManager.default.fileExists(atPath: preferredFileURL.path) {
            let icon = NSWorkspace.shared.icon(forFile: preferredFileURL.path)
            imageCache[cacheKey] = icon
            return icon
        }
        let fallback = NSWorkspace.shared.icon(forFile: "/Applications/Gemini.app")
        imageCache[cacheKey] = fallback
        return fallback
    }

    public static func makeMenuBarTemplateImage(pointSize: CGFloat = 18) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: false) { rect in
            let s = rect.width / 18.0
            NSGraphicsContext.current?.shouldAntialias = true

            // Crisp thin tilted orbital arc connecting the twin stars
            NSGraphicsContext.saveGraphicsState()
            let orbitTransform = NSAffineTransform()
            orbitTransform.translateX(by: 9.0 * s, yBy: 9.0 * s)
            orbitTransform.rotate(byDegrees: 44.0)
            orbitTransform.concat()

            let orbitPath = NSBezierPath(
                ovalIn: NSRect(
                    x: -5.9 * s,
                    y: -2.05 * s,
                    width: 11.8 * s,
                    height: 4.1 * s
                )
            )
            orbitPath.lineWidth = 0.95 * s
            orbitPath.lineCapStyle = .round
            NSColor.black.withAlphaComponent(0.78).setStroke()
            orbitPath.stroke()
            NSGraphicsContext.restoreGraphicsState()

            // Generous clear halos so both 4-point stars remain sharply separated at 18pt
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(
                ovalIn: NSRect(
                    x: (4.9 - 3.0) * s,
                    y: (5.0 - 3.0) * s,
                    width: 6.0 * s,
                    height: 6.0 * s
                )
            ).fill()
            NSBezierPath(
                ovalIn: NSRect(
                    x: (13.1 - 2.5) * s,
                    y: (13.0 - 2.5) * s,
                    width: 5.0 * s,
                    height: 5.0 * s
                )
            ).fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.black.setFill()
            fourPointStarPath(center: NSPoint(x: 4.9 * s, y: 5.0 * s), outerRadius: 4.7 * s, innerRadius: 1.0 * s).fill()
            fourPointStarPath(center: NSPoint(x: 13.1 * s, y: 13.0 * s), outerRadius: 3.8 * s, innerRadius: 0.85 * s).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func fourPointStarPath(center: NSPoint, outerRadius: CGFloat, innerRadius: CGFloat) -> NSBezierPath {
        let top = NSPoint(x: center.x, y: center.y + outerRadius)
        let right = NSPoint(x: center.x + outerRadius, y: center.y)
        let bottom = NSPoint(x: center.x, y: center.y - outerRadius)
        let left = NSPoint(x: center.x - outerRadius, y: center.y)

        let path = NSBezierPath()
        path.move(to: top)
        path.curve(
            to: right,
            controlPoint1: NSPoint(x: center.x + innerRadius * 0.42, y: center.y + innerRadius),
            controlPoint2: NSPoint(x: center.x + innerRadius, y: center.y + innerRadius * 0.42)
        )
        path.curve(
            to: bottom,
            controlPoint1: NSPoint(x: center.x + innerRadius, y: center.y - innerRadius * 0.42),
            controlPoint2: NSPoint(x: center.x + innerRadius * 0.42, y: center.y - innerRadius)
        )
        path.curve(
            to: left,
            controlPoint1: NSPoint(x: center.x - innerRadius * 0.42, y: center.y - innerRadius),
            controlPoint2: NSPoint(x: center.x - innerRadius, y: center.y - innerRadius * 0.42)
        )
        path.curve(
            to: top,
            controlPoint1: NSPoint(x: center.x - innerRadius, y: center.y + innerRadius * 0.42),
            controlPoint2: NSPoint(x: center.x - innerRadius * 0.42, y: center.y + innerRadius)
        )
        path.close()
        return path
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
            nsView.updateAppURL(appURL)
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

    public func updateAppURL(_ newURL: URL) {
        appURL = newURL
        iconImage = CastorIconLoader.loadNSImage(preferredFileURL: newURL)
        needsDisplay = true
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
