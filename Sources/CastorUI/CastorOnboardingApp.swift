import AppKit
import ApplicationServices
import CastorAX
import SwiftUI

@MainActor
public enum CastorOnboardingApp {
    private static var windowDelegate: OnboardingWindowDelegate?
    private static var floatingDragController: FloatingAccessibilityDragController?

    public static func run(initialStep: Int = 0, autoOpenSettings: Bool = true, language: AppLanguage? = nil) {
        if let language {
            CastorLocalization.setTransientLanguage(language)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.applicationIconImage = CastorIconLoader.loadNSImage()

        let viewModel = OnboardingViewModel(initialStep: initialStep, isSnapshot: false)
        viewModel.startPollingTCC()

        let rootView = OnboardingView(viewModel: viewModel)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "Castor"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .windowBackgroundColor
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 740, height: 540))

        if let screenFrame = NSScreen.main?.visibleFrame {
            let x = screenFrame.minX + max(40, (screenFrame.width - 740) * 0.34)
            let y = screenFrame.minY + (screenFrame.height - 540) * 0.56
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        let controller: FloatingAccessibilityDragController?
        if viewModel.permissionTier == .legacyMacOS26OrEarlier {
            let legacyController = FloatingAccessibilityDragController(viewModel: viewModel, mainWindow: window)
            floatingDragController = legacyController
            controller = legacyController

            viewModel.onOpenSettingsRequested = { [weak legacyController] in
                legacyController?.resetDismissalAndShow()
            }
            viewModel.onAccessibilityGranted = { [weak legacyController] in
                legacyController?.handleAccessibilityGranted()
            }
        } else {
            floatingDragController = nil
            controller = nil
            viewModel.onOpenSettingsRequested = nil
            viewModel.onAccessibilityGranted = nil
        }

        let delegate = OnboardingWindowDelegate(viewModel: viewModel, floatingDragController: controller)
        window.delegate = delegate
        windowDelegate = delegate

        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        if initialStep == 0 && !viewModel.tccTrusted {
            controller?.start()
        }

        if autoOpenSettings && initialStep == 0 && !AXPrimitives.checkAccessibilityTrustedForGemini() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                viewModel.openAccessibilitySettings()
            }
        }

        app.run()
    }

    private static var snapshotSchemeIsDark: Bool {
        ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_APPEARANCE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "dark"
    }

    public static func renderSnapshot(to outputURL: URL, step: Int = 0, language: AppLanguage? = nil) throws {
        CastorLocalization.setTransientLanguage(language)
        defer { CastorLocalization.setTransientLanguage(nil) }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let dark = snapshotSchemeIsDark
        let viewModel = OnboardingViewModel(initialStep: step, isSnapshot: true)
        let view = OnboardingView(viewModel: viewModel)
            .environment(\.colorScheme, dark ? .dark : .light)
            .preferredColorScheme(dark ? .dark : .light)
        try writePNG(of: view, to: outputURL, dark: dark)
    }

    public static func renderFloatingHUDSnapshot(to outputURL: URL, language: AppLanguage? = nil) throws {
        CastorLocalization.setTransientLanguage(language)
        defer { CastorLocalization.setTransientLanguage(nil) }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let dark = snapshotSchemeIsDark
        let viewModel = OnboardingViewModel(initialStep: 0, isSnapshot: true)
        let hud = FloatingAccessibilityDragHUDView(
            appURL: viewModel.appBundleURL,
            state: FloatingHUDState(),
            isSnapshot: true
        )
        .environment(\.colorScheme, dark ? .dark : .light)
        .preferredColorScheme(dark ? .dark : .light)
        try writePNG(of: hud, to: outputURL, dark: dark)
    }

    private static func writePNG<V: View>(of view: V, to outputURL: URL, dark: Bool) throws {
        let hosting = NSHostingView(rootView: view)
        let nsAppearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        hosting.appearance = nsAppearance
        let fitting = hosting.fittingSize
        let size = NSSize(width: max(1, fitting.width), height: max(1, fitting.height))
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = nsAppearance
        window.backgroundColor = .windowBackgroundColor
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(
                domain: "CastorUI",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to render snapshot"]
            )
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "CastorUI",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode snapshot PNG"]
            )
        }

        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try pngData.write(to: outputURL, options: .atomic)
    }
}

@MainActor
private final class OnboardingWindowDelegate: NSObject, NSWindowDelegate {
    private let viewModel: OnboardingViewModel
    private weak var floatingDragController: FloatingAccessibilityDragController?

    init(viewModel: OnboardingViewModel, floatingDragController: FloatingAccessibilityDragController?) {
        self.viewModel = viewModel
        self.floatingDragController = floatingDragController
    }

    func windowWillClose(_ notification: Notification) {
        floatingDragController?.stop()
        viewModel.stopPolling()
        NSApp.terminate(nil)
    }
}
