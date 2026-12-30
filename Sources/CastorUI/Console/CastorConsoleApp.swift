import AppKit
import ApplicationServices
import CastorAX
import QuartzCore
import SwiftUI

@MainActor
public enum CastorConsoleApp {
    private static var appDelegate: CastorConsoleAppDelegate?

    public static func run(
        initialTab: ConsoleStore.ConsoleTab = .tasks,
        openNewTask: Bool = false,
        language: AppLanguage? = nil
    ) {
        if let language {
            CastorLocalization.setTransientLanguage(language)
        }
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
        showNewTask: Bool = false,
        language: AppLanguage? = nil
    ) throws {
        CastorLocalization.setTransientLanguage(language)
        defer { CastorLocalization.setTransientLanguage(nil) }
        let darkSnapshot = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_APPEARANCE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "dark"
        let transientPreset = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_THEME"]
            .flatMap(AppThemePreset.parse)
        CastorTheme.setTransientOverride(
            appearance: darkSnapshot ? .dark : .light,
            preset: transientPreset
        )
        defer { CastorTheme.setTransientOverride(appearance: nil, preset: nil) }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let store = ConsoleStore.makeSnapshotStore(tab: tab, showNewTask: showNewTask)
        let isMenuBarSnapshot = ProcessInfo.processInfo.environment["CASTOR_SNAPSHOT_MENUBAR"] == "1"
        let snapshotScheme: ColorScheme = darkSnapshot ? .dark : .light
        let nsAppearance = NSAppearance(named: darkSnapshot ? .darkAqua : .aqua)

        let hosting: NSView
        let targetSize: NSSize

        if isMenuBarSnapshot {
            let popRoot = MenuBarPopoverView(store: store)
                .environment(\.colorScheme, snapshotScheme)
                .preferredColorScheme(snapshotScheme)
            let popHost = NSHostingView(rootView: popRoot)
            popHost.appearance = nsAppearance
            popHost.frame = NSRect(x: 0, y: 0, width: 344, height: 480)
            popHost.layoutSubtreeIfNeeded()
            let measured = popHost.fittingSize
            let resolvedSize = NSSize(width: 344, height: min(580, max(360, ceil(measured.height))))
            popHost.frame = NSRect(origin: .zero, size: resolvedSize)
            hosting = popHost
            targetSize = resolvedSize
        } else {
            let resolvedSize = NSSize(width: 1140, height: 720)
            let rootView = ConsoleMainView(store: store)
            let view = rootView
                .frame(width: resolvedSize.width, height: resolvedSize.height)
                .environment(\.colorScheme, snapshotScheme)
                .preferredColorScheme(snapshotScheme)
            let mainHost = NSHostingView(rootView: view)
            mainHost.appearance = nsAppearance
            mainHost.frame = NSRect(origin: .zero, size: resolvedSize)
            hosting = mainHost
            targetSize = resolvedSize
        }

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: targetSize),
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
private final class CastorConsoleWindow: NSWindow {
    var onCollapseToMenuBar: (() -> Void)?

    override func miniaturize(_ sender: Any?) {
        if let onCollapseToMenuBar {
            onCollapseToMenuBar()
        } else {
            super.miniaturize(sender)
        }
    }
}

@MainActor
private final class CastorConsoleAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let store: ConsoleStore
    private let initialTab: ConsoleStore.ConsoleTab
    private let openNewTask: Bool

    private var consoleWindow: CastorConsoleWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var floatingDragController: FloatingAccessibilityDragController?

    private var statusItem: NSStatusItem?
    private var statusPopover: NSPopover?
    private var statusContextMenu: NSMenu?
    private var statusSummaryItem: NSMenuItem?
    private var toggleWindowItem: NSMenuItem?
    private var newTaskMenuItem: NSMenuItem?
    private var openGeminiMenuItem: NSMenuItem?
    private var restartDaemonMenuItem: NSMenuItem?
    private var tccSetupMenuItem: NSMenuItem?
    private var checkForUpdatesMenuItem: NSMenuItem?
    private var languageMenuItem: NSMenuItem?
    private var languageAutoItem: NSMenuItem?
    private var languageEnItem: NSMenuItem?
    private var languageZhItem: NSMenuItem?
    private var themeMenuItem: NSMenuItem?
    private var appearanceItems: [AppAppearancePreference: NSMenuItem] = [:]
    private var themePresetItems: [AppThemePreset: NSMenuItem] = [:]
    private var quitStatusMenuItem: NSMenuItem?
    private var languageObserver: NSObjectProtocol?
    private var themeObserver: NSObjectProtocol?

    private var activeTaskCount: Int = 0
    private var daemonOnline: Bool = false
    private var tccTrusted: Bool = AXPrimitives.checkAccessibilityTrustedForGemini()
    private var hideGeneration: Int = 0

    init(store: ConsoleStore, initialTab: ConsoleStore.ConsoleTab, openNewTask: Bool) {
        self.store = store
        self.initialTab = initialTab
        self.openNewTask = openNewTask
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        CastorTheme.applyToApplication()
        installMainMenu()
        installStatusItem()

        if languageObserver == nil {
            languageObserver = NotificationCenter.default.addObserver(
                forName: CastorLocalization.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshLocalizedMenus()
                }
            }
        }

        if themeObserver == nil {
            themeObserver = NotificationCenter.default.addObserver(
                forName: CastorTheme.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    CastorTheme.applyToApplication()
                    self?.statusPopover?.appearance = NSApp.appearance
                    self?.statusPopover?.contentViewController?.view.appearance = NSApp.appearance
                    self?.refreshLocalizedMenus()
                }
            }
        }

        store.onStatusSummaryChanged = { [weak self] activeCount, daemonOnline, tccTrusted in
            self?.updateStatusItem(activeCount: activeCount, daemonOnline: daemonOnline, tccTrusted: tccTrusted)
        }
        store.onOpenOnboardingRequested = { [weak self] in
            self?.showOnboardingWindow(autoOpenSettings: true)
        }
        store.onOpenSettingsRequested = { [weak self] tab in
            self?.showSettingsWindow(tab: tab)
        }
        store.onHideToMenuBarRequested = { [weak self] in
            self?.hideConsoleToMenuBar()
        }
        store.updater.onStateChanged = { [weak self] state in
            self?.updateCheckForUpdatesMenuItem(state: state)
        }

        store.start()

        if AXPrimitives.checkAccessibilityTrustedForGemini() {
            showConsoleWindow(tab: initialTab, newTask: openNewTask)
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if AXPrimitives.checkAccessibilityTrustedForGemini() {
            showConsoleWindow()
        } else if !flag {
            showOnboardingWindow(autoOpenSettings: true)
        } else if let onboardingWindow {
            bringWindowToFront(onboardingWindow)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let obs = languageObserver {
            NotificationCenter.default.removeObserver(obs)
            languageObserver = nil
        }
        if let obs = themeObserver {
            NotificationCenter.default.removeObserver(obs)
            themeObserver = nil
        }
        floatingDragController?.stop()
        store.onboardingViewModel.stopPolling()
        store.stop()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === consoleWindow {
            hideConsoleToMenuBar()
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }

        if closing === settingsWindow {
            settingsWindow = nil
        }

        if closing === onboardingWindow {
            floatingDragController?.stop()
            store.onboardingViewModel.stopPolling()
            onboardingWindow = nil

            if AXPrimitives.checkAccessibilityTrustedForGemini() && consoleWindow == nil {
                showConsoleWindow(tab: initialTab, newTask: openNewTask)
                return
            }
        }

        updateDockPolicy()
    }

    // MARK: - Window Management

    private func showConsoleWindow(tab: ConsoleStore.ConsoleTab? = nil, newTask: Bool = false) {
        if let tab {
            store.selectTab(tab)
        }
        if newTask {
            store.openNewTaskComposer()
        }

        let wasHidden = !(consoleWindow?.isVisible ?? false)

        if consoleWindow == nil {
            let rootView = ConsoleMainView(store: store)
            let hosting = NSHostingController(rootView: rootView)
            let window = CastorConsoleWindow(contentViewController: hosting)
            window.title = "Castor"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.backgroundColor = .windowBackgroundColor
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 940, height: 600)
            window.setContentSize(NSSize(width: 1140, height: 720))
            window.center()
            window.delegate = self
            window.onCollapseToMenuBar = { [weak self] in
                self?.hideConsoleToMenuBar()
            }
            consoleWindow = window
        }

        hideGeneration += 1
        if let window = consoleWindow {
            bringWindowToFront(window, fadeIn: wasHidden)
        }
        store.setConsoleVisible(true)
    }

    private func bringWindowToFront(_ window: NSWindow, fadeIn: Bool = false) {
        if let popover = statusPopover, popover.isShown {
            let prevAnimates = popover.animates
            popover.animates = false
            popover.performClose(nil)
            popover.animates = prevAnimates
        }

        let wasAccessory = (NSApp.activationPolicy() != .regular)
        if wasAccessory {
            NSApp.setActivationPolicy(.regular)
        }
        NSApp.unhide(nil)

        window.collectionBehavior.insert(.moveToActiveSpace)
        window.collectionBehavior.insert(.fullScreenPrimary)

        if window.isMiniaturized {
            window.deminiaturize(nil)
        }

        let shouldFade = fadeIn && !window.isVisible
        window.alphaValue = shouldFade ? 0.0 : 1.0

        // Briefly elevate to `.floating` so macOS 14+ cooperative activation cannot leave
        // the window buried beneath another app when restored from `.accessory` / menu bar.
        window.level = .floating
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate(ignoringOtherApps: true)

        if shouldFade {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                window.animator().alphaValue = 1.0
            }
        }

        let expectedGen = hideGeneration
        let delay: TimeInterval = wasAccessory ? 0.08 : 0.03
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.hideGeneration == expectedGen, window.isVisible else { return }
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                NSApp.activate(ignoringOtherApps: true)
                window.level = .normal
                window.makeKeyAndOrderFront(nil)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self, weak window] in
            Task { @MainActor [weak self, weak window] in
                guard let self, let window, self.hideGeneration == expectedGen, window.isVisible, !NSApp.isActive else { return }
                NSRunningApplication.current.activate(options: [.activateAllWindows])
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func hideConsoleToMenuBar() {
        guard let window = consoleWindow, window.isVisible else {
            store.setConsoleVisible(false)
            updateDockPolicy()
            return
        }
        hideGeneration += 1
        let expectedGen = hideGeneration
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.14
            window.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.hideGeneration == expectedGen else { return }
                self.consoleWindow?.orderOut(nil)
                self.consoleWindow?.alphaValue = 1.0
                self.store.setConsoleVisible(false)
                self.updateDockPolicy()
            }
        })
    }

    private func showOnboardingWindow(autoOpenSettings: Bool) {
        NSApp.setActivationPolicy(.regular)

        let vm = store.onboardingViewModel
        vm.currentStep = 0
        vm.startPollingTCC()

        if onboardingWindow == nil {
            let rootView = OnboardingView(viewModel: vm)
            let hosting = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hosting)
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

            window.delegate = self
            onboardingWindow = window
        }

        if vm.permissionTier == .legacyMacOS26OrEarlier {
            if floatingDragController == nil {
                floatingDragController = FloatingAccessibilityDragController(viewModel: vm, mainWindow: onboardingWindow)
            }
        } else {
            floatingDragController?.stop()
            floatingDragController = nil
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

        if let onboardingWindow {
            bringWindowToFront(onboardingWindow)
        }

        if !vm.tccTrusted {
            controller?.start()
            if autoOpenSettings {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    vm.openAccessibilitySettings()
                }
            }
        }
    }

    private func showSettingsWindow(tab: ConsoleStore.PrefsTab? = nil) {
        let target = tab ?? store.selectedPrefsTab
        if store.selectedPrefsTab != target {
            store.selectPrefsTab(target)
        }
        if store.sidebarCollapsed {
            store.toggleSidebar()
        }
        if store.selectedTab != .settings || !store.settingsExpanded {
            store.selectTab(.settings)
        }
        showConsoleWindow(tab: nil)
    }

    private func updateDockPolicy() {
        let consoleVisible = consoleWindow?.isVisible ?? false
        let settingsVisible = settingsWindow?.isVisible ?? false
        let onboardingVisible = onboardingWindow?.isVisible ?? false
        if !consoleVisible && !settingsVisible && !onboardingVisible {
            NSApp.setActivationPolicy(.accessory)
        } else {
            NSApp.setActivationPolicy(.regular)
        }
    }

    // MARK: - Menu Bar NSStatusItem

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = CastorIconLoader.makeMenuBarTemplateImage(pointSize: 18)
            button.imagePosition = .imageLeading
            button.toolTip = L("Castor — Background Tasks for Gemini", zh: "Castor — Gemini 后台任务调度中心")
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        let popoverRoot = MenuBarPopoverView(
            store: store,
            onOpenMainWindow: { [weak self] in
                self?.menuOpenConsole(nil)
            },
            onOpenTask: { [weak self] taskId in
                self?.jumpToTask(id: taskId)
            },
            onNewTask: { [weak self] in
                self?.menuNewTask(nil)
            },
            onOpenSettings: { [weak self] in
                self?.menuSelectTabSettings(nil)
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        let popController = NSHostingController(rootView: popoverRoot)
        popover.contentViewController = popController
        self.statusPopover = popover

        let menu = NSMenu()
        menu.delegate = self

        let summaryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        summaryItem.isEnabled = false
        menu.addItem(summaryItem)
        self.statusSummaryItem = summaryItem

        menu.addItem(NSMenuItem.separator())

        let toggleItem = NSMenuItem(title: L("Show Castor", zh: "打开 Castor 控制台"), action: #selector(menuToggleConsole(_:)), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        self.toggleWindowItem = toggleItem

        let newTaskItem = NSMenuItem(title: L("New Task…", zh: "新建任务…"), action: #selector(menuNewTask(_:)), keyEquivalent: "n")
        newTaskItem.target = self
        menu.addItem(newTaskItem)
        self.newTaskMenuItem = newTaskItem

        menu.addItem(NSMenuItem.separator())

        let geminiItem = NSMenuItem(title: L("Open Gemini", zh: "打开 Gemini"), action: #selector(menuOpenGemini(_:)), keyEquivalent: "")
        geminiItem.target = self
        menu.addItem(geminiItem)
        self.openGeminiMenuItem = geminiItem

        let restartDaemonItem = NSMenuItem(title: L("Restart Service", zh: "重启后台服务"), action: #selector(menuRestartDaemon(_:)), keyEquivalent: "")
        restartDaemonItem.target = self
        menu.addItem(restartDaemonItem)
        self.restartDaemonMenuItem = restartDaemonItem

        let tccItem = NSMenuItem(title: L("Accessibility Setup…", zh: "辅助功能权限向导…"), action: #selector(menuOpenOnboarding(_:)), keyEquivalent: "")
        tccItem.target = self
        menu.addItem(tccItem)
        self.tccSetupMenuItem = tccItem

        let updateItem = NSMenuItem(title: L("Check for Updates…", zh: "检查更新…"), action: #selector(menuCheckForUpdates(_:)), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)
        self.checkForUpdatesMenuItem = updateItem

        let langItem = NSMenuItem(title: L("Language / 语言", zh: "语言 / Language"), action: nil, keyEquivalent: "")
        let langSubmenu = NSMenu()

        let autoItem = NSMenuItem(title: L("System Default", zh: "跟随系统"), action: #selector(menuSelectLanguageAuto(_:)), keyEquivalent: "")
        autoItem.target = self
        langSubmenu.addItem(autoItem)
        self.languageAutoItem = autoItem

        let enItem = NSMenuItem(title: "English", action: #selector(menuSelectLanguageEnglish(_:)), keyEquivalent: "")
        enItem.target = self
        langSubmenu.addItem(enItem)
        self.languageEnItem = enItem

        let zhItem = NSMenuItem(title: "简体中文", action: #selector(menuSelectLanguageChinese(_:)), keyEquivalent: "")
        zhItem.target = self
        langSubmenu.addItem(zhItem)
        self.languageZhItem = zhItem

        langItem.submenu = langSubmenu
        menu.addItem(langItem)
        self.languageMenuItem = langItem

        let themeItem = NSMenuItem(title: L("Theme", zh: "外观主题"), action: nil, keyEquivalent: "")
        let themeSubmenu = buildThemeMenu()
        themeItem.submenu = themeSubmenu
        menu.addItem(themeItem)
        self.themeMenuItem = themeItem

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L("Quit Castor", zh: "退出 Castor"), action: #selector(menuQuitUI(_:)), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        self.quitStatusMenuItem = quitItem

        self.statusContextMenu = menu
        self.statusItem = item
        refreshLocalizedMenus()
        updateStatusItem(activeCount: 0, daemonOnline: false, tccTrusted: AXPrimitives.checkAccessibilityTrustedForGemini())
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let item = statusItem, let button = item.button else { return }
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)

        if isRightClick, let menu = statusContextMenu {
            statusPopover?.performClose(sender)
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
            return
        }

        if let popover = statusPopover {
            if popover.isShown {
                popover.performClose(sender)
            } else {
                popover.appearance = NSApp.appearance
                if let hostingView = popover.contentViewController?.view {
                    hostingView.appearance = NSApp.appearance
                }
                Task { @MainActor [weak self] in
                    await self?.store.refreshAll(quiet: true)
                }
                NSApp.activate(ignoringOtherApps: true)
                popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            }
        }
    }

    private func refreshLocalizedMenus() {
        installMainMenu()
        statusItem?.button?.toolTip = L("Castor — Background Tasks for Gemini", zh: "Castor — Gemini 后台任务调度中心")
        let isFrontVisible = consoleWindow?.isVisible == true && NSApp.isActive
        toggleWindowItem?.title = isFrontVisible
            ? L("Hide to Menu Bar", zh: "收起至状态栏")
            : L("Show Castor", zh: "打开 Castor 控制台")
        newTaskMenuItem?.title = L("New Task…", zh: "新建任务…")
        openGeminiMenuItem?.title = L("Open Gemini", zh: "打开 Gemini")
        restartDaemonMenuItem?.title = L("Restart Service", zh: "重启后台服务")
        tccSetupMenuItem?.title = L("Accessibility Setup…", zh: "辅助功能权限向导…")
        languageMenuItem?.title = L("Language / 语言", zh: "语言 / Language")
        languageAutoItem?.title = L("System Default", zh: "跟随系统")
        quitStatusMenuItem?.title = L("Quit Castor", zh: "退出 Castor")

        let pref = CastorLocalization.preference
        languageAutoItem?.state = pref == .system ? .on : .off
        languageEnItem?.state = pref == .en ? .on : .off
        languageZhItem?.state = pref == .zhHans ? .on : .off

        themeMenuItem?.title = L("Theme", zh: "外观主题")
        let curAppearance = CastorTheme.appearancePreference
        for (ap, item) in appearanceItems {
            item.title = ap.title
            item.state = (ap == curAppearance) ? .on : .off
        }
        let curPreset = CastorTheme.themePreset
        for (preset, item) in themePresetItems {
            item.title = preset.title
            item.state = (preset == curPreset) ? .on : .off
        }

        updateCheckForUpdatesMenuItem(state: store.updater.state)
        updateStatusItem(activeCount: activeTaskCount, daemonOnline: daemonOnline, tccTrusted: tccTrusted)
    }

    private func updateCheckForUpdatesMenuItem(state: UpdateState) {
        switch state {
        case .checking:
            checkForUpdatesMenuItem?.title = L("Checking for Updates…", zh: "正在检查更新…")
        case .available(let rel):
            checkForUpdatesMenuItem?.title = L("Update Available: v\(rel.version)…", zh: "发现新版本 v\(rel.version)…")
        case .downloading(let rel, _, _):
            checkForUpdatesMenuItem?.title = L("Updating to v\(rel.version)…", zh: "正在更新至 v\(rel.version)…")
        case .readyToRestart(let rel):
            checkForUpdatesMenuItem?.title = L("Restart to Update (v\(rel.version))", zh: "重启以完成更新 (v\(rel.version))")
        case .idle, .upToDate, .error:
            checkForUpdatesMenuItem?.title = L("Check for Updates…", zh: "检查更新…")
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        let isFrontVisible = consoleWindow?.isVisible == true && NSApp.isActive
        toggleWindowItem?.title = isFrontVisible
            ? L("Hide to Menu Bar", zh: "收起至状态栏")
            : L("Show Castor", zh: "打开 Castor 控制台")
        let pref = CastorLocalization.preference
        languageAutoItem?.state = pref == .system ? .on : .off
        languageEnItem?.state = pref == .en ? .on : .off
        languageZhItem?.state = pref == .zhHans ? .on : .off
    }

    private func updateStatusItem(activeCount: Int, daemonOnline: Bool, tccTrusted: Bool) {
        self.activeTaskCount = activeCount
        self.daemonOnline = daemonOnline
        self.tccTrusted = tccTrusted

        if let button = statusItem?.button {
            button.title = activeCount > 0 ? " \(activeCount)" : ""
        }

        let daemonText = daemonOnline ? L("Running", zh: "运行中") : L("Stopped", zh: "已停止")
        let tccText = tccTrusted ? L("Ready", zh: "已就绪") : L("Permission Needed", zh: "待授权")
        statusSummaryItem?.title = L(
            "Service: \(daemonText) · \(tccText) · \(activeCount) Active",
            zh: "后台服务: \(daemonText) · \(tccText) · \(activeCount) 个任务运行中"
        )
    }

    // MARK: - Native Menu Bar (Enables ⌘C/⌘V/⌘A/⌘Z/⌘N/⌘W/⌘M in Text Fields)

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("Open Castor", zh: "打开 Castor"), action: #selector(menuOpenConsole(_:)), keyEquivalent: "")
        let settingsMenuItem = NSMenuItem(title: L("Settings…", zh: "设置…"), action: #selector(menuSelectTabSettings(_:)), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: L("Quit Castor", zh: "退出 Castor"), action: #selector(menuQuitUI(_:)), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: L("File", zh: "文件"))
        let newTaskItem = NSMenuItem(title: L("New Task…", zh: "新建任务…"), action: #selector(menuNewTask(_:)), keyEquivalent: "n")
        newTaskItem.target = self
        fileMenu.addItem(newTaskItem)
        let cmdPaletteItem = NSMenuItem(title: L("Quick Jump…", zh: "快速跳转…"), action: #selector(menuToggleCommandPalette(_:)), keyEquivalent: "k")
        cmdPaletteItem.target = self
        fileMenu.addItem(cmdPaletteItem)
        fileMenu.addItem(NSMenuItem.separator())
        let tabTasksItem = NSMenuItem(title: L("Tasks", zh: "任务"), action: #selector(menuSelectTabTasks(_:)), keyEquivalent: "1")
        tabTasksItem.target = self
        fileMenu.addItem(tabTasksItem)
        let tabPoolItem = NSMenuItem(title: L("Sessions", zh: "会话"), action: #selector(menuSelectTabPool(_:)), keyEquivalent: "2")
        tabPoolItem.target = self
        fileMenu.addItem(tabPoolItem)
        let tabRoutingItem = NSMenuItem(title: L("Routing", zh: "账号路由"), action: #selector(menuSelectTabRouting(_:)), keyEquivalent: "3")
        tabRoutingItem.target = self
        fileMenu.addItem(tabRoutingItem)
        let tabAgentsItem = NSMenuItem(title: L("Agents", zh: "客户端集成"), action: #selector(menuSelectTabAgents(_:)), keyEquivalent: "4")
        tabAgentsItem.target = self
        fileMenu.addItem(tabAgentsItem)
        fileMenu.addItem(NSMenuItem.separator())
        let toggleSidebarItem = NSMenuItem(title: L("Toggle Sidebar", zh: "显示/隐藏侧边栏"), action: #selector(menuToggleSidebar(_:)), keyEquivalent: "\\")
        toggleSidebarItem.target = self
        fileMenu.addItem(toggleSidebarItem)
        fileMenu.addItem(NSMenuItem.separator())
        let closeItem = NSMenuItem(title: L("Hide to Menu Bar", zh: "收起至状态栏"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileMenu.addItem(closeItem)
        fileMenuItem.submenu = fileMenu

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L("Edit", zh: "编辑"))
        editMenu.addItem(withTitle: L("Undo", zh: "撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: L("Redo", zh: "重做"), action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L("Cut", zh: "剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("Copy", zh: "复制"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("Paste", zh: "粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("Select All", zh: "全选"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = buildThemeMenu(title: L("View", zh: "外观"))
        viewMenuItem.submenu = viewMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L("Window", zh: "窗口"))
        let hideMenuItem = NSMenuItem(title: L("Hide to Menu Bar", zh: "收起至状态栏"), action: #selector(menuHideToMenuBar(_:)), keyEquivalent: "m")
        hideMenuItem.target = self
        windowMenu.addItem(hideMenuItem)
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Actions

    @objc private func menuToggleConsole(_ sender: Any?) {
        if consoleWindow?.isVisible == true && NSApp.isActive {
            hideConsoleToMenuBar()
        } else {
            menuOpenConsole(sender)
        }
    }

    @objc private func menuHideToMenuBar(_ sender: Any?) {
        hideConsoleToMenuBar()
    }

    @objc private func menuOpenConsole(_ sender: Any?) {
        if AXPrimitives.checkAccessibilityTrustedForGemini() {
            showConsoleWindow()
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    @objc private func menuNewTask(_ sender: Any?) {
        if AXPrimitives.checkAccessibilityTrustedForGemini() {
            showConsoleWindow(tab: .tasks, newTask: true)
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
    }

    @objc private func menuToggleCommandPalette(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else {
            showOnboardingWindow(autoOpenSettings: true)
            return
        }
        if consoleWindow?.isVisible != true {
            showConsoleWindow()
        }
        withAnimation(ConsoleMotion.overlay) {
            store.showCommandPalette.toggle()
            if !store.showCommandPalette {
                store.commandPaletteQuery = ""
            }
        }
    }

    private func jumpToTask(id: String) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else {
            showOnboardingWindow(autoOpenSettings: true)
            return
        }
        showConsoleWindow(tab: .tasks)
        store.selectTask(id)
    }

    @objc private func menuSelectTabTasks(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        showConsoleWindow(tab: .tasks)
    }

    @objc private func menuSelectTabRouting(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        showConsoleWindow(tab: .routing)
    }

    @objc private func menuSelectTabPool(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        showConsoleWindow(tab: .pool)
    }

    @objc private func menuSelectTabAgents(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        showConsoleWindow(tab: .integrations)
    }

    @objc private func menuToggleSidebar(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        if consoleWindow?.isVisible != true {
            showConsoleWindow()
        }
        store.toggleSidebar()
    }

    @objc private func menuSelectTabSettings(_ sender: Any?) {
        guard AXPrimitives.checkAccessibilityTrustedForGemini() else { return }
        showSettingsWindow(tab: store.selectedPrefsTab)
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

    @objc private func menuCheckForUpdates(_ sender: Any?) {
        if case .readyToRestart = store.updater.state {
            store.updater.restartIntoUpdatedApp()
            return
        }
        if AXPrimitives.checkAccessibilityTrustedForGemini() {
            showSettingsWindow(tab: .updates)
        } else {
            showOnboardingWindow(autoOpenSettings: true)
        }
        store.updater.checkForUpdates(manual: true)
    }

    @objc private func menuSelectLanguageAuto(_ sender: Any?) {
        store.setLanguagePreference(.system)
    }

    @objc private func menuSelectLanguageEnglish(_ sender: Any?) {
        store.setLanguagePreference(.en)
    }

    private func buildThemeMenu(title: String = "") -> NSMenu {
        let menu = NSMenu(title: title)
        let curAppearance = CastorTheme.appearancePreference
        let isMainBuild = title.isEmpty

        if isMainBuild {
            appearanceItems.removeAll()
            themePresetItems.removeAll()
        }

        for ap in AppAppearancePreference.allCases {
            let item = NSMenuItem(
                title: ap.title,
                action: #selector(menuSelectAppearance(_:)),
                keyEquivalent: ""
            )
            item.representedObject = ap.rawValue
            item.target = self
            item.state = (ap == curAppearance) ? .on : .off
            menu.addItem(item)
            if isMainBuild {
                appearanceItems[ap] = item
            }
        }

        menu.addItem(NSMenuItem.separator())

        let curPreset = CastorTheme.themePreset
        for preset in AppThemePreset.allCases {
            let item = NSMenuItem(
                title: preset.title,
                action: #selector(menuSelectThemePreset(_:)),
                keyEquivalent: ""
            )
            item.representedObject = preset.rawValue
            item.target = self
            item.state = (preset == curPreset) ? .on : .off
            menu.addItem(item)
            if isMainBuild {
                themePresetItems[preset] = item
            }
        }
        return menu
    }

    @objc private func menuSelectAppearance(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let parsed = AppAppearancePreference.parse(raw) else { return }
        store.setAppearancePreference(parsed)
    }

    @objc private func menuSelectThemePreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let parsed = AppThemePreset.parse(raw) else { return }
        store.setThemePreset(parsed)
    }

    @objc private func menuSelectLanguageChinese(_ sender: Any?) {
        store.setLanguagePreference(.zhHans)
    }

    @objc private func menuQuitUI(_ sender: Any?) {
        NSApp.terminate(nil)
    }
}
