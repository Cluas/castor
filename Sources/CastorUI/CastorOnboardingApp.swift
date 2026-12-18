import AppKit
import ApplicationServices
import SwiftUI

@MainActor
public enum CastorOnboardingApp {
    private static var windowDelegate: OnboardingWindowDelegate?

    public static func run(initialStep: Int = 0, autoOpenSettings: Bool = true) {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.applicationIconImage = CastorIconLoader.loadNSImage()

        let viewModel = OnboardingViewModel(initialStep: initialStep, isSnapshot: false)
        viewModel.startPollingTCC()

        let rootView = OnboardingView(viewModel: viewModel)
            .preferredColorScheme(.dark)
        let hostingController = NSHostingController(rootView: rootView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "Castor"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.035, green: 0.05, blue: 0.11, alpha: 1.0)
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 760, height: 560))

        // Position slightly left of screen center so System Settings sits comfortably beside it.
        if let screenFrame = NSScreen.main?.visibleFrame {
            let x = screenFrame.minX + max(40, (screenFrame.width - 760) * 0.28)
            let y = screenFrame.minY + (screenFrame.height - 560) * 0.56
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        let delegate = OnboardingWindowDelegate(viewModel: viewModel)
        window.delegate = delegate
        windowDelegate = delegate

        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)

        if autoOpenSettings && initialStep == 0 && !AXIsProcessTrusted() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                viewModel.openAccessibilitySettings()
            }
        }

        app.run()
    }

    public static func renderSnapshot(to outputURL: URL, step: Int = 0) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let viewModel = OnboardingViewModel(initialStep: step, isSnapshot: true)
        let view = OnboardingView(viewModel: viewModel)
            .preferredColorScheme(.dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0

        guard let cgImage = renderer.cgImage else {
            throw NSError(
                domain: "CastorUI",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to render OnboardingView snapshot"]
            )
        }

        let rep = NSBitmapImageRep(cgImage: cgImage)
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

    init(viewModel: OnboardingViewModel) {
        self.viewModel = viewModel
    }

    func windowWillClose(_ notification: Notification) {
        viewModel.stopPolling()
        NSApp.terminate(nil)
    }
}
