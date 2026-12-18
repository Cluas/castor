import AppKit
import CoreGraphics
import SwiftUI

// MARK: - Native AppKit Draggable Row (Works even while inactive / non-activating panel)

@MainActor
public final class DraggableAppRowNSView: NSView, NSDraggingSource {
    public var appURL: URL {
        didSet {
            if appURL != oldValue {
                iconImage = CastorIconLoader.loadNSImage(preferredFileURL: appURL)
                needsDisplay = true
            }
        }
    }
    public var onDraggingChanged: ((Bool) -> Void)?

    private var iconImage: NSImage
    private var mouseDownPoint: NSPoint?
    private var isHovered = false
    private var isDraggingNow = false
    private var trackingAreaRef: NSTrackingArea?

    public init(appURL: URL) {
        self.appURL = appURL
        self.iconImage = CastorIconLoader.loadNSImage(preferredFileURL: appURL)
        super.init(frame: NSRect(x: 0, y: 0, width: 342, height: 44))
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

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    public override func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    public override func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    public override func resetCursorRects() {
        addCursorRect(bounds, cursor: isDraggingNow ? .closedHand : .openHand)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        let cardRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)

        let fillColor: NSColor
        if isDraggingNow {
            fillColor = NSColor(calibratedRed: 0.14, green: 0.22, blue: 0.36, alpha: 0.92)
        } else if isHovered {
            fillColor = NSColor(calibratedWhite: 1.0, alpha: 0.085)
        } else {
            fillColor = NSColor(calibratedWhite: 1.0, alpha: 0.045)
        }
        fillColor.setFill()
        cardPath.fill()

        let strokeColor: NSColor
        if isDraggingNow || isHovered {
            strokeColor = NSColor(calibratedRed: 0.34, green: 0.86, blue: 1.00, alpha: 0.78)
        } else {
            strokeColor = NSColor(calibratedWhite: 1.0, alpha: 0.22)
        }
        strokeColor.setStroke()
        cardPath.lineWidth = isHovered || isDraggingNow ? 1.25 : 1.0
        cardPath.stroke()

        let iconSize: CGFloat = 24
        let iconRect = NSRect(
            x: 12,
            y: (bounds.height - iconSize) * 0.5,
            width: iconSize,
            height: iconSize
        )
        iconImage.draw(
            in: iconRect,
            from: .zero,
            operation: .sourceOver,
            fraction: isDraggingNow ? 0.65 : 1.0
        )

        let title = "Castor" as NSString
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(isDraggingNow ? 0.72 : 0.96),
        ]
        let titleSize = title.size(withAttributes: titleAttrs)
        let titleOrigin = NSPoint(
            x: iconRect.maxX + 10,
            y: (bounds.height - titleSize.height) * 0.5
        )
        title.draw(at: titleOrigin, withAttributes: titleAttrs)

        let hint = (isDraggingNow
            ? L("Drop in list ↑", zh: "拖放至上方列表 ↑")
            : L("Drag ↑", zh: "向上拖拽 ↑")) as NSString
        let hintColor = (isHovered || isDraggingNow)
            ? NSColor(calibratedRed: 0.34, green: 0.86, blue: 1.00, alpha: 0.92)
            : NSColor.white.withAlphaComponent(0.45)
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: hintColor,
        ]
        let hintSize = hint.size(withAttributes: hintAttrs)
        let hintOrigin = NSPoint(
            x: bounds.width - hintSize.width - 12,
            y: (bounds.height - hintSize.height) * 0.5
        )
        hint.draw(at: hintOrigin, withAttributes: hintAttrs)
    }

    public override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
    }

    public override func mouseDragged(with event: NSEvent) {
        guard !isDraggingNow, let start = mouseDownPoint else { return }
        let current = convert(event.locationInWindow, from: nil)
        guard hypot(current.x - start.x, current.y - start.y) >= 3.0 else { return }

        let pillSize = NSSize(width: 168, height: 40)
        let dragImage = NSImage(size: pillSize)
        dragImage.lockFocus()
        let pillRect = NSRect(origin: .zero, size: pillSize).insetBy(dx: 0.5, dy: 0.5)
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: 10, yRadius: 10)
        NSColor(calibratedRed: 0.08, green: 0.11, blue: 0.22, alpha: 0.95).setFill()
        pillPath.fill()
        NSColor(calibratedRed: 0.34, green: 0.86, blue: 1.00, alpha: 0.85).setStroke()
        pillPath.lineWidth = 1.2
        pillPath.stroke()

        iconImage.draw(
            in: NSRect(x: 10, y: 8, width: 24, height: 24),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        let pillTitle = "Castor" as NSString
        let pillAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let pillTitleSize = pillTitle.size(withAttributes: pillAttrs)
        pillTitle.draw(
            at: NSPoint(x: 42, y: (pillSize.height - pillTitleSize.height) * 0.5),
            withAttributes: pillAttrs
        )
        dragImage.unlockFocus()

        let originX = max(0, min(bounds.width - pillSize.width, start.x - pillSize.width * 0.5))
        let dragFrame = NSRect(
            x: originX,
            y: (bounds.height - pillSize.height) * 0.5,
            width: pillSize.width,
            height: pillSize.height
        )

        let draggingItem = NSDraggingItem(pasteboardWriter: appURL.standardizedFileURL as NSURL)
        draggingItem.setDraggingFrame(dragFrame, contents: dragImage)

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

public struct DraggableAppRowView: NSViewRepresentable {
    public let appURL: URL
    @Binding public var isDragging: Bool

    public var appLanguage: AppLanguage

    public init(appURL: URL, isDragging: Binding<Bool>, appLanguage: AppLanguage = CastorLocalization.language) {
        self.appURL = appURL
        self._isDragging = isDragging
        self.appLanguage = appLanguage
    }

    public func makeNSView(context: Context) -> DraggableAppRowNSView {
        let view = DraggableAppRowNSView(appURL: appURL)
        view.onDraggingChanged = { dragging in
            DispatchQueue.main.async {
                isDragging = dragging
            }
        }
        return view
    }

    public func updateNSView(_ nsView: DraggableAppRowNSView, context: Context) {
        if nsView.appURL != appURL {
            nsView.appURL = appURL
        }
        nsView.onDraggingChanged = { dragging in
            DispatchQueue.main.async {
                isDragging = dragging
            }
        }
        nsView.needsDisplay = true
    }
}

// MARK: - Gemini-Style Floating Non-Activating HUD View

@MainActor
public final class FloatingHUDState: ObservableObject {
    @Published public var isDragging: Bool = false
    @Published public var appLanguage: AppLanguage = CastorLocalization.language

    public init() {}
}

public struct FloatingAccessibilityDragHUDView: View {
    public let appURL: URL
    public let isSnapshot: Bool
    @ObservedObject public var state: FloatingHUDState
    public let onDismiss: () -> Void

    public static let size = NSSize(width: 378, height: 136)

    public init(
        appURL: URL,
        state: FloatingHUDState,
        isSnapshot: Bool = false,
        onDismiss: @escaping () -> Void = {}
    ) {
        self.appURL = appURL
        self.state = state
        self.isSnapshot = isSnapshot
        self.onDismiss = onDismiss
    }

    public var body: some View {
        TimelineView(.animation(
            minimumInterval: 1.0 / 60.0,
            paused: isSnapshot || state.isDragging
        )) { context in
            let bobOffset: CGFloat = {
                if isSnapshot || state.isDragging { return -1.5 }
                return CGFloat(sin(context.date.timeIntervalSinceReferenceDate * 3.4) * 2.5)
            }()

            let _ = state.appLanguage
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color(red: 0.28, green: 0.64, blue: 1.00))
                        .offset(y: bobOffset)
                        .padding(.top, 2)

                    Text(L(
                        "Drag and drop Castor into the Accessibility list above",
                        zh: "将 Castor 拖放到上方的「辅助功能」列表中"
                    ))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if isSnapshot {
                    snapshotRow
                } else {
                    DraggableAppRowView(appURL: appURL, isDragging: $state.isDragging, appLanguage: state.appLanguage)
                        .frame(height: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.082, green: 0.098, blue: 0.145).opacity(0.96))

                    RadialGradient(
                        colors: [Color(red: 0.34, green: 0.86, blue: 1.00).opacity(0.11), .clear],
                        center: .topLeading,
                        startRadius: 8,
                        endRadius: 210
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
            )
        }
        .preferredColorScheme(.dark)
    }

    private var snapshotRow: some View {
        HStack(spacing: 10) {
            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: appURL))
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)

            Text("Castor")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.96))

            Spacer()

            Text(L("Drag ↑", zh: "向上拖拽 ↑"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
        )
    }
}

// MARK: - Non-Activating NSPanel Controller Docked to System Settings

@MainActor
public final class FloatingAccessibilityDragController {
    private let viewModel: OnboardingViewModel
    private let hudState = FloatingHUDState()
    private weak var mainWindow: NSWindow?
    private var panel: NSPanel?
    private var pollTimer: Timer?
    private var languageObserver: NSObjectProtocol?
    private var userDismissed: Bool = false

    public init(viewModel: OnboardingViewModel, mainWindow: NSWindow?) {
        self.viewModel = viewModel
        self.mainWindow = mainWindow
    }

    public func start() {
        hudState.appLanguage = CastorLocalization.language
        if languageObserver == nil {
            languageObserver = NotificationCenter.default.addObserver(
                forName: CastorLocalization.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.hudState.appLanguage = CastorLocalization.language
                }
            }
        }
        ensurePanel()
        if pollTimer == nil {
            let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncPositionAndVisibility()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            pollTimer = timer
        }
        syncPositionAndVisibility()
    }

    public func resetDismissalAndShow() {
        userDismissed = false
        if pollTimer == nil {
            start()
        } else {
            syncPositionAndVisibility()
        }
    }

    public func handleAccessibilityGranted() {
        stop()
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    public func stop() {
        if let obs = languageObserver {
            NotificationCenter.default.removeObserver(obs)
            languageObserver = nil
        }
        pollTimer?.invalidate()
        pollTimer = nil
        panel?.orderOut(nil)
        panel?.close()
        panel = nil
    }

    private func ensurePanel() {
        guard panel == nil else { return }

        let hudSize = FloatingAccessibilityDragHUDView.size
        let contentView = FloatingAccessibilityDragHUDView(
            appURL: viewModel.appBundleURL,
            state: hudState,
            isSnapshot: false,
            onDismiss: { [weak self] in
                guard let self else { return }
                self.userDismissed = true
                self.panel?.orderOut(nil)
            }
        )

        let hosting = NSHostingView(rootView: contentView)
        hosting.frame = NSRect(origin: .zero, size: hudSize)

        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: hudSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.contentView = hosting
        p.isFloatingPanel = true
        p.level = .floating
        p.becomesKeyOnlyIfNeeded = true
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovable = false
        p.isMovableByWindowBackground = false
        p.appearance = NSAppearance(named: .darkAqua)
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        self.panel = p
    }

    private func syncPositionAndVisibility() {
        guard let panel else { return }

        guard !viewModel.tccTrusted,
              viewModel.currentStep == 0,
              !userDismissed,
              let settingsBounds = Self.findSystemSettingsWindowBounds() else {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let ownBundle = Bundle.main.bundleIdentifier
        let shouldShow = hudState.isDragging ||
            frontBundle == "com.apple.systempreferences" ||
            (ownBundle != nil && frontBundle == ownBundle)

        guard shouldShow else {
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        let hudSize = FloatingAccessibilityDragHUDView.size
        let primaryHeight = NSScreen.screens.first?.frame.height ?? NSScreen.main?.frame.height ?? 900
        let appKitBottom = primaryHeight - settingsBounds.maxY

        let preferredX: CGFloat
        if settingsBounds.width >= hudSize.width + 48 {
            preferredX = settingsBounds.maxX - hudSize.width - 24
        } else {
            preferredX = settingsBounds.minX + (settingsBounds.width - hudSize.width) * 0.5
        }
        let preferredY = appKitBottom + 24

        let targetFrame = clampOriginToScreen(
            origin: NSPoint(x: preferredX, y: preferredY),
            size: hudSize,
            referencePoint: NSPoint(x: settingsBounds.midX, y: appKitBottom + settingsBounds.height * 0.5)
        )

        let currentOrigin = panel.frame.origin
        if hypot(currentOrigin.x - targetFrame.x, currentOrigin.y - targetFrame.y) > 1.0 || !panel.isVisible {
            panel.setFrameOrigin(targetFrame)
        }

        if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    private func clampOriginToScreen(origin: NSPoint, size: NSSize, referencePoint: NSPoint) -> NSPoint {
        let matchingScreen = NSScreen.screens.first(where: { $0.frame.contains(referencePoint) }) ?? NSScreen.main
        guard let visible = matchingScreen?.visibleFrame else {
            return origin
        }
        let minX = visible.minX + 8
        let maxX = max(minX, visible.maxX - size.width - 8)
        let minY = visible.minY + 8
        let maxY = max(minY, visible.maxY - size.height - 8)
        return NSPoint(
            x: min(maxX, max(minX, origin.x)),
            y: min(maxY, max(minY, origin.y))
        )
    }

    private static func findSystemSettingsWindowBounds() -> CGRect? {
        let settingsPID = NSWorkspace.shared.runningApplications
            .first(where: { $0.bundleIdentifier == "com.apple.systempreferences" })?
            .processIdentifier

        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let rawList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var bestRect: CGRect?
        var bestArea: CGFloat = 0

        for item in rawList {
            let layer = (item[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
            guard layer == 0 else { continue }

            let ownerPID = (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let ownerName = item[kCGWindowOwnerName as String] as? String ?? ""
            let matchesSettings = (settingsPID != nil && ownerPID == settingsPID) ||
                ownerName == "System Settings" ||
                ownerName == "系统设置"
            guard matchesSettings else { continue }

            guard let boundsDict = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 300,
                  rect.height >= 300 else {
                continue
            }

            let area = rect.width * rect.height
            if area > bestArea {
                bestArea = area
                bestRect = rect
            }
        }

        return bestRect
    }
}
