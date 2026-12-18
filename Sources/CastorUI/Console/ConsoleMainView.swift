import AppKit
import SwiftUI

public struct ConsoleMainView: View {
    @ObservedObject public var store: ConsoleStore

    public init(store: ConsoleStore) {
        self.store = store
    }

    public var body: some View {
        ZStack {
            obsidianCanvas

            HStack(spacing: 0) {
                sidebar
                    .frame(width: 214)

                Rectangle()
                    .fill(ConsolePalette.subtleDivider)
                    .frame(width: 1)

                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if store.showNewTaskSheet {
                NewTaskSheetView(store: store, draft: store.newTaskDraft)
                    .transition(.opacity)
                    .zIndex(20)
            }

            if let toast = store.toastMessage {
                VStack {
                    HStack {
                        Spacer()
                        toastBanner(message: toast, isError: store.toastIsError)
                    }
                    .padding(.top, 14)
                    .padding(.trailing, 18)
                    Spacer()
                }
                .zIndex(30)
                .allowsHitTesting(false)
            }
        }
        .frame(minWidth: 920, minHeight: 580)
        .frame(
            idealWidth: 1060,
            idealHeight: 680
        )
        .preferredColorScheme(.dark)
    }

    // MARK: - Ambient Canvas

    private var obsidianCanvas: some View {
        ZStack {
            LinearGradient(
                colors: [ConsolePalette.canvasTop, ConsolePalette.canvasMid, ConsolePalette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [ConsolePalette.cyanGlow.opacity(0.10), .clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 520
            )

            RadialGradient(
                colors: [ConsolePalette.indigoGlow.opacity(0.12), .clear],
                center: .bottomTrailing,
                startRadius: 30,
                endRadius: 540
            )
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Safe clearance below macOS window traffic lights
            Spacer().frame(height: 28)

            // Brand header
            HStack(spacing: 8) {
                Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text("CASTOR")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .tracking(1.1)
                        .foregroundStyle(ConsolePalette.textPrimary)
                    Text("v\(store.daemonHealth?.daemonVersion ?? "0.1.0") Console")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(ConsolePalette.cyanGlow.opacity(0.82))
                }

                Spacer()

                Button {
                    store.onHideToMenuBarRequested?()
                } label: {
                    Image(systemName: "menubar.arrow.up.rectangle")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(ConsolePalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .buttonStyle(.plain)
                .help("Hide to Menu Bar (⌘M)")
            }
            .padding(.horizontal, 14)

            // Primary Dispatch CTA
            Button {
                store.openNewTaskComposer()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text("New Task")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text("⌘N")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.75))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white.opacity(0.16)))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [ConsolePalette.sapphire, ConsolePalette.indigoGlow],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .buttonStyle(ConsolePressButtonStyle())
            .padding(.horizontal, 12)

            // Navigation items
            VStack(spacing: 4) {
                sidebarNavItem(.tasks, badge: store.activeTaskCount > 0 ? "\(store.activeTaskCount)" : nil, badgeTint: ConsolePalette.cyanGlow)
                sidebarNavItem(.pool, badge: store.poolStatus.map { "\($0.slots.count)" }, badgeTint: Color.white.opacity(0.65))
                sidebarNavItem(.integrations, badge: store.effectiveTCCTrusted ? nil : "!", badgeTint: ConsolePalette.amber)
            }
            .padding(.horizontal, 10)

            Spacer()

            // Compact System Health footer card
            VStack(alignment: .leading, spacing: 8) {
                sidebarStatusRow(
                    title: "Service",
                    value: store.daemonConnected ? "Running" : "Stopped",
                    ok: store.daemonConnected
                )
                sidebarStatusRow(
                    title: "Accessibility",
                    value: store.effectiveTCCTrusted ? "Granted" : "Required",
                    ok: store.effectiveTCCTrusted
                )
                sidebarStatusRow(
                    title: "Gemini",
                    value: (store.daemonHealth?.geminiRunning ?? store.onboardingViewModel.geminiRunning)
                        ? "Running"
                        : ((store.daemonHealth?.geminiInstalled ?? store.onboardingViewModel.geminiInstalled) ? "Ready" : "Not Found"),
                    ok: store.daemonHealth?.geminiInstalled ?? store.onboardingViewModel.geminiInstalled
                )

                if !store.daemonConnected {
                    ConsoleActionButton(
                        store.isManagingDaemon ? "Starting..." : "Start Service",
                        icon: "bolt.fill",
                        style: .primary,
                        compact: true,
                        disabled: store.isManagingDaemon
                    ) {
                        store.startOrRestartDaemon()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                } else if !store.effectiveTCCTrusted {
                    ConsoleActionButton(
                        "Grant Accessibility",
                        icon: "lock.open.fill",
                        style: .glass,
                        compact: true
                    ) {
                        store.onOpenOnboardingRequested?()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.cardFill)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ConsolePalette.cardBorder, lineWidth: 1))
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .background(ConsolePalette.sidebarFill)
    }

    private func sidebarNavItem(_ tab: ConsoleStore.ConsoleTab, badge: String?, badgeTint: Color) -> some View {
        let selected = store.selectedTab == tab
        let hovered = store.hoveredTab == tab
        return Button {
            store.selectTab(tab)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(selected ? ConsolePalette.cyanGlow : ConsolePalette.textSecondary)
                    .frame(width: 18)

                Text(tab.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? ConsolePalette.textPrimary : ConsolePalette.textSecondary)

                Spacer()

                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badgeTint.opacity(0.16)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? ConsolePalette.surfaceSelected : (hovered ? Color.white.opacity(0.055) : Color.white.opacity(0.001)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(selected ? ConsolePalette.cyanGlow.opacity(0.28) : Color.white.opacity(0.001), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .buttonStyle(.plain)
        .onHover { isHovered in
            store.hoveredTab = isHovered ? tab : (store.hoveredTab == tab ? nil : store.hoveredTab)
        }
    }

    private func sidebarStatusRow(title: String, value: String, ok: Bool) -> some View {
        HStack(spacing: 7) {
            Circle()
                .fill(ok ? ConsolePalette.emerald : ConsolePalette.amber)
                .frame(width: 6.5, height: 6.5)
                .shadow(color: (ok ? ConsolePalette.emerald : ConsolePalette.amber).opacity(0.55), radius: 3)

            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(ConsolePalette.textMuted)

            Spacer()

            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(ok ? ConsolePalette.textPrimary : ConsolePalette.amber)
                .lineLimit(1)
        }
    }

    // MARK: - Main Tab Host

    @ViewBuilder
    private var mainContent: some View {
        switch store.selectedTab {
        case .tasks:
            TasksWorkbenchView(store: store)
        case .pool:
            SlotPoolView(store: store)
        case .integrations:
            IntegrationsView(store: store, onboarding: store.onboardingViewModel)
        }
    }

    private func toastBanner(message: String, isError: Bool) -> some View {
        let tint = isError ? ConsolePalette.coral : ConsolePalette.emerald
        return HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(2)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 0.055, green: 0.075, blue: 0.145).opacity(0.96))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tint.opacity(0.45), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}
