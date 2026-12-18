import AppKit
import ApplicationServices
import SwiftUI

@MainActor
public enum CastorConsoleApp {
    private static var appDelegate: CastorConsoleAppDelegate?

    public static func run(initialTab: ConsoleStore.ConsoleTab = .tasks, openNewTask: Bool = false) {
        let app = NSApplication.shared
        app.applicationIconImage = CastorIconLoader.loadNSImage()

        let store = ConsoleStore(initialTab: initialTab, openNewTask: openNewTask, isSnapshot: false)
        let delegate = CastorConsoleAppDelegate(store: store, initialTab: initialTab, openNewTask: openNewTask)
        appDelegate = delegate
        app.delegate = delegate
        app.run()
    }

    public static func renderConsoleSnapshot(
        to outputURL: URL,
        tab: ConsoleStore.ConsoleTab = .tasks,
        showNewTask: Bool = false
    ) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let store = ConsoleStore.makeSnapshotStore(tab: tab, showNewTask: showNewTask)
        let targetSize = NSSize(width: 1060, height: 680)
        let view = ConsoleMainView(store: store)
            .frame(width: targetSize.width, height: targetSize.height)
            .preferredColorScheme(.dark)

        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(origin: .zero, size: targetSize)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.031, green: 0.043, blue: 0.102, alpha: 1.0)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        hosting.displayIfNeeded()

        guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else {
            throw NSError(
                domain: "CastorUI",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap rep for console snapshot"]
            )
        }
        hosting.cacheDisplay(in: hosting.bounds, to: rep)

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(
                domain: "CastorUI",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to encode console snapshot PNG"]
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
private final class CastorConsoleAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store: ConsoleStore
    private let initialTab: ConsoleStore.ConsoleTab
    private let openNewTask: Bool

    private var consoleWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var floatingDragController: FloatingAccessibilityDragController?

    private var statusItem: NSStatusItem?
    private var statusSummaryItem: NSMenuItem?

    private var activeTaskCount: Int = 0
    private var daemonOnline: Bool = false
    private var tccTrusted: Bool = AXIsProcessTrusted()

    init(store: ConsoleStore, initialTab: ConsoleStore.ConsoleTab, openNewTask: Bool) {
        self.store = store
        self.initialTab = initialTab
        self.openNewTask = openNewTask
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        installStatusItem()

        store.onStatusSummaryChanged = { [weak self] activeCount, daemonOnline, tccTrusted in
            self?.updateStatusItem(activeCount: activeCount, daemonOnline: daemonOnline, tccTrusted: tccTrusted)
        }
        store.onOpenOnboardingRequested = { [weak self] in
            self?.showOnboardingWindow(autoOpenSettings: true)
        }

        store.start()

        if AXIsProcessTrusted() {
            showConsoleWindow(tab: initialTab, newTask: openNewTask)
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if AXIsProcessTrusted() {
            showConsoleWindow()
        } else if !flag {
            showOnboardingWindow(autoOpenSettings: true)
        } else {
            onboardingWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        floatingDragController?.stop()
        store.onboardingViewModel.stopPolling()
        store.stop()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }

        if closing === onboardingWindow {
            floatingDragController?.stop()
            store.onboardingViewModel.stopPolling()
            onboardingWindow = nil

            if AXIsProcessTrusted() && consoleWindow == nil {
                showConsoleWindow(tab: initialTab, newTask: openNewTask)
                return
            }
        }

        updateDockPolicy()
    }

    // MARK: - Window Management

    private func showConsoleWindow(tab: ConsoleStore.ConsoleTab? = nil, newTask: Bool = false) {
        if let tab {
            store.selectedTab = tab
        }
        if newTask {
            store.openNewTaskComposer()
        }

        NSApp.setActivationPolicy(.regular)

        if consoleWindow == nil {
            let rootView = ConsoleMainView(store: store)
                .preferredColorScheme(.dark)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Castor"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0.031, green: 0.043, blue: 0.102, alpha: 1.0)
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 920, height: 580)
            window.setContentSize(NSSize(width: 1060, height: 680))
            window.center()
            window.delegate = self
            consoleWindow = window
        }

        consoleWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        Task { @MainActor [weak self] in
            await self?.store.refreshAll(quiet: true)
        }
    }

    private func showOnboardingWindow(autoOpenSettings: Bool) {
        NSApp.setActivationPolicy(.regular)

        let vm = store.onboardingViewModel
        vm.currentStep = 0
        vm.startPollingTCC()

        if onboardingWindow == nil {
            let rootView = OnboardingView(viewModel: vm)
                .preferredColorScheme(.dark)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Castor"
            window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0.035, green: 0.05, blue: 0.11, alpha: 1.0)
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 760, height: 560))

            if let screenFrame = NSScreen.main?.visibleFrame {
                let x = screenFrame.minX + max(40, (screenFrame.width - 760) * 0.28)
                let y = screenFrame.minY + (screenFrame.height - 560) * 0.56
                window.setFrameOrigin(NSPoint(x: x, y: y))
            } else {
                window.center()
            }

            window.delegate = self
            onboardingWindow = window
        }

        if floatingDragController == nil {
            floatingDragController = FloatingAccessibilityDragController(viewModel: vm, mainWindow: onboardingWindow)
        }

        let controller = floatingDragController
        vm.onOpenSettingsRequested = { [weak controller] in
            controller?.resetDismissalAndShow()
        }
        vm.onAccessibilityGranted = { [weak self, weak controller] in
            controller?.handleAccessibilityGranted()
            self?.store.localTCCTrusted = true
            Task { @MainActor [weak self] in
                await self?.store.refreshAll(quiet: true)
            }
        }
        vm.onOnboardingCompleted = { [weak self, weak controller] in
            controller?.stop()
            self?.onboardingWindow?.orderOut(nil)
            self?.onboardingWindow = nil
            self?.showConsoleWindow(tab: self?.initialTab, newTask: self?.openNewTask ?? false)
        }

        onboardingWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        if !vm.tccTrusted {
            controller?.start()
            if autoOpenSettings {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    vm.openAccessibilitySettings()
                }
            }
        }
    }

    private func updateDockPolicy() {
        let consoleVisible = consoleWindow?.isVisible ?? false
        let onboardingVisible = onboardingWindow?.isVisible ?? false
        if !consoleVisible && !onboardingVisible {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
    }

    // MARK: - Menu Bar NSStatusItem

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = Self.makeMenuBarIconImage(preferredFileURL: store.onboardingViewModel.appBundleURL)
            button.imagePosition = .imageLeading
            button.toolTip = "Castor — Gemini Task Control Plane"
        }

        let menu = NSMenu()
        let summaryItem = NSMenuItem(title: "Daemon: checking…", action: nil, keyEquivalent: "")
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)
        self.statusSummaryItem = summaryItem

        menu.addItem(NSMenuItem.separator())

        let openItem = NSMenuItem(title: "Open Castor Console", action: #selector(menuOpenConsole(_:)), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let newTaskItem = NSMenuItem(title: "New Task…", action: #selector(menuNewTask(_:)), keyEquivalent: "n")
        newTaskItem.target = self
        menu.addItem(newTaskItem)

        menu.addItem(NSMenuItem.separator())

        let geminiItem = NSMenuItem(title: "Open Gemini.app", action: #selector(menuOpenGemini(_:)), keyEquivalent: "")
        geminiItem.target = self
        menu.addItem(geminiItem)

        let restartDaemonItem = NSMenuItem(title: "Restart Daemon", action: #selector(menuRestartDaemon(_:)), keyEquivalent: "")
        restartDaemonItem.target = self
        menu.addItem(restartDaemonItem)

        let tccItem = NSMenuItem(title: "Accessibility Setup…", action: #selector(menuOpenOnboarding(_:)), keyEquivalent: "")
        tccItem.target = self
        menu.addItem(tccItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit Castor UI", action: #selector(menuQuitUI(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        self.statusItem = item
        updateStatusItem(activeCount: 0, daemonOnline: false, tccTrusted: AXIsProcessTrusted())
    }

    private func updateStatusItem(activeCount: Int, daemonOnline: Bool, tccTrusted: Bool) {
        self.activeTaskCount = activeCount
        self.daemonOnline = daemonOnline
        self.tccTrusted = tccTrusted

        if let button = statusItem?.button {
            button.title = activeCount > 0 ? " \(activeCount)" : ""
        }

        let daemonText = daemonOnline ? "Online" : "Offline"
        let tccText = tccTrusted ? "TCC OK" : "TCC Needed"
        statusSummaryItem?.title = "Daemon: \(daemonText) · \(tccText) · \(activeCount) Active"
    }

    private static func makeMenuBarIconImage(preferredFileURL: URL?) -> NSImage {
        let base = CastorIconLoader.loadNSImage(preferredFileURL: preferredFileURL)
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        let path = NSBezierPath(roundedRect: NSRect(origin: .zero, size: size), xRadius: 4.5, yRadius: 4.5)
        path.addClip()
        base.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1.0)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }

    // MARK: - Native Menu Bar (Enables ⌘C/⌘V/⌘A/⌘Z/⌘N/⌘W in Text Fields)

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Open Castor Console", action: #selector(menuOpenConsole(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "Quit Castor UI", action: #selector(menuQuitUI(_:)), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let newTaskItem = NSMenuItem(title: "New Task…", action: #selector(menuNewTask(_:)), keyEquivalent: "n")
        newTaskItem.target = self
        fileMenu.addItem(newTaskItem)
        let closeItem = NSMenuItem(title: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Actions

    @objc private func menuOpenConsole(_ sender: Any?) {
        if AXIsProcessTrusted() {
            showConsoleWindow()
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    @objc private func menuNewTask(_ sender: Any?) {
        if AXIsProcessTrusted() {
            showConsoleWindow(tab: .tasks, newTask: true)
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    @objc private func menuOpenGemini(_ sender: Any?) {
        store.onboardingViewModel.openGeminiApp()
    }

    @objc private func menuRestartDaemon(_ sender: Any?) {
        store.startOrRestartDaemon()
    }

    @objc private func menuOpenOnboarding(_ sender: Any?) {
        showOnboardingWindow(autoOpenSettings: true)
    }

    @objc private func menuQuitUI(_ sender: Any?) {
        NSApp.terminate(nil)
    }
}
