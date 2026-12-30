import CastorProtocol
import SwiftUI

internal struct RoutingTopologyView: View {
    @ObservedObject var store: ConsoleStore
    @Environment(\.colorScheme) private var colorScheme

    private struct LeftRouteNode: Identifiable {
        let id: String
        let title: String
        let pattern: String
        let targetAlias: String?
        let isExplicitRule: Bool
    }

    var body: some View {
        let _ = store.appLanguage
        let _ = store.themeRevision
        let accounts = store.accountsList?.accounts ?? []
        let routes = store.accountsList?.routes ?? []
        let activeAlias = store.activeAccountAlias
        let autoRouteEnabled = store.accountsList?.autoRouteSwitchEnabled ?? true
        let adaptiveEnabled = store.accountsList?.adaptiveFailoverEnabled ?? true
        let cooldownSec = Int(store.accountsList?.minSwitchCooldownSec ?? 180)
        let cooldownOptions = Array(Set([15, 60, 180, 300, 600, cooldownSec])).sorted()
        let leftNodes = buildLeftNodes(routes: routes, activeAlias: activeAlias)

        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 18) {
                // Header status strip (Magpie style)
                HStack(spacing: 8) {
                    Text(L("ROUTING", zh: "智能路由"))
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(ConsolePalette.textSecondary)

                    Circle()
                        .fill(store.daemonConnected ? ConsolePalette.success : ConsolePalette.textMuted)
                        .frame(width: 6.5, height: 6.5)

                    Text(
                        autoRouteEnabled
                            ? L("live · automatic folder-to-account dispatch", zh: "实时 · 按工作目录自动分配与调度 Gemini 账号")
                            : L("manual · dispatch stays on active account", zh: "手动模式 · 任务仅发往当前活跃账号")
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(ConsolePalette.textMuted)

                    Spacer()

                    ConsoleActionButton(
                        L("Sync Accounts", zh: "同步账号与头像"),
                        icon: "arrow.clockwise",
                        style: .secondary,
                        compact: true
                    ) {
                        Task { await store.refreshAccounts(syncLabels: true) }
                    }
                }

                // Hero Magpie Topology Card
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(
                                accounts.isEmpty
                                    ? L("Sign in to Gemini.app to see account topology", zh: "在 Gemini.app 中登录账号后将展示路由拓扑")
                                    : L("\(accounts.count) Gemini accounts · \(routes.count) directory rules", zh: "已识别 \(accounts.count) 个 Gemini 账号 · \(routes.count) 条目录路由规则")
                            )
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textPrimary)

                            Text(
                                L(
                                    "Smart Routing directs tasks matching a folder rule to the owning account, and fails over if rate-limited.",
                                    zh: "匹配目录规则的任务会安全调度至对应账号；若当前账号触发限流，将自动故障转移至可用账号。"
                                )
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(ConsolePalette.textSecondary)
                        }

                        Spacer(minLength: 12)

                        HStack(spacing: 12) {
                            Toggle(
                                L("Auto-Route", zh: "自动路由"),
                                isOn: Binding(
                                    get: { autoRouteEnabled },
                                    set: { store.updateAccountPolicy(autoRouteSwitchEnabled: $0) }
                                )
                            )
                            .toggleStyle(.switch)
                            .controlSize(.small)

                            Toggle(
                                L("Auto-Failover", zh: "限流转移"),
                                isOn: Binding(
                                    get: { adaptiveEnabled },
                                    set: { store.updateAccountPolicy(adaptiveFailoverEnabled: $0) }
                                )
                            )
                            .toggleStyle(.switch)
                            .controlSize(.small)
                        }
                        .font(.system(size: 11.5))
                    }

                    // 3-Column Bezier Topology Canvas
                    topologyDiagram(
                        leftNodes: leftNodes,
                        accounts: accounts,
                        activeAlias: activeAlias,
                        autoRouteEnabled: autoRouteEnabled
                    )

                    ConsoleHairline()

                    // Bottom Telemetry Strip
                    HStack(spacing: 20) {
                        let totalActiveTasks = accounts.reduce(0) { $0 + $1.activeTaskCount }
                        let totalIdleSlots = accounts.reduce(0) { $0 + $1.idleSlotCount }
                        metricItem(value: "\(accounts.count)", label: L("accounts", zh: "账号数"))
                        metricItem(value: "\(routes.count)", label: L("routes", zh: "路由规则"))
                        metricItem(value: "\(totalActiveTasks)", label: L("active", zh: "执行中"))
                        metricItem(value: "\(totalIdleSlots)", label: L("warm slots", zh: "空闲会话"))

                        Spacer()

                        HStack(spacing: 6) {
                            Text(L("Cooldown", zh: "冷却保护"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(ConsolePalette.textSecondary)
                            Picker(
                                "",
                                selection: Binding(
                                    get: { cooldownSec },
                                    set: { store.updateAccountPolicy(minSwitchCooldownSec: Double($0)) }
                                )
                            ) {
                                ForEach(cooldownOptions, id: \.self) { sec in
                                    Text(sec >= 60 && sec % 60 == 0 ? "\(sec / 60)m" : "\(sec)s").tag(sec)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 78)
                        }
                    }
                }
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(ConsolePalette.elevatedSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                        )
                )

                // Directory Routing Rules Card
                routingRulesCard(accounts: accounts, routes: routes)
            }
            .frame(maxWidth: 920, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .background(ConsolePalette.detailCanvas)
    }

    private func buildLeftNodes(routes: [AccountRouteRule], activeAlias: String?) -> [LeftRouteNode] {
        if !routes.isEmpty {
            return Array(routes.prefix(6)).map { rule in
                LeftRouteNode(
                    id: rule.id,
                    title: ConsolePathFormatter.shortName(rule.pattern),
                    pattern: rule.pattern,
                    targetAlias: rule.accountAlias,
                    isExplicitRule: true
                )
            }
        }
        let folders = store.availableConnectedFolders
        if !folders.isEmpty {
            return Array(folders.prefix(4)).map { folder in
                LeftRouteNode(
                    id: folder,
                    title: ConsolePathFormatter.shortName(folder),
                    pattern: ConsolePathFormatter.tilde(folder),
                    targetAlias: activeAlias,
                    isExplicitRule: false
                )
            }
        }
        return [
            LeftRouteNode(
                id: "default_ws",
                title: L("Any Workspace", zh: "任意工作目录"),
                pattern: L("No custom rules yet", zh: "暂未配置目录路由"),
                targetAlias: activeAlias,
                isExplicitRule: false
            ),
        ]
    }

    private func topologyDiagram(
        leftNodes: [LeftRouteNode],
        accounts: [AccountInfo],
        activeAlias: String?,
        autoRouteEnabled: Bool
    ) -> some View {
        let leftRowH: CGFloat = 54
        let leftSpacing: CGFloat = 8
        let rightRowH: CGFloat = 62
        let rightSpacing: CGFloat = 8
        let leftTotalH = CGFloat(leftNodes.count) * leftRowH + CGFloat(max(0, leftNodes.count - 1)) * leftSpacing
        let rightCount = max(1, accounts.count)
        let rightTotalH = CGFloat(rightCount) * rightRowH + CGFloat(max(0, rightCount - 1)) * rightSpacing
        let canvasHeight = max(176, max(leftTotalH, rightTotalH))

        return ZStack {
            GeometryReader { geo in
                let leftX: CGFloat = 200
                let hubLeftX: CGFloat = max(leftX + 28, geo.size.width * 0.36 - 72)
                let hubRightX: CGFloat = hubLeftX + 144
                let rightX: CGFloat = max(hubRightX + 28, geo.size.width * 0.56)
                let hubMidY = geo.size.height / 2

                let leftStartY = (geo.size.height - leftTotalH) / 2
                let rightStartY = (geo.size.height - rightTotalH) / 2

                if !store.isSnapshot {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                        topologyCanvas(
                            leftX: leftX,
                            hubLeftX: hubLeftX,
                            hubRightX: hubRightX,
                            rightX: rightX,
                            hubMidY: hubMidY,
                            leftStartY: leftStartY,
                            rightStartY: rightStartY,
                            leftRowH: leftRowH,
                            leftSpacing: leftSpacing,
                            rightRowH: rightRowH,
                            rightSpacing: rightSpacing,
                            leftNodes: leftNodes,
                            accounts: accounts,
                            activeAlias: activeAlias,
                            flowPhase: tl.date.timeIntervalSinceReferenceDate
                        )
                    }
                } else {
                    topologyCanvas(
                        leftX: leftX,
                        hubLeftX: hubLeftX,
                        hubRightX: hubRightX,
                        rightX: rightX,
                        hubMidY: hubMidY,
                        leftStartY: leftStartY,
                        rightStartY: rightStartY,
                        leftRowH: leftRowH,
                        leftSpacing: leftSpacing,
                        rightRowH: rightRowH,
                        rightSpacing: rightSpacing,
                        leftNodes: leftNodes,
                        accounts: accounts,
                        activeAlias: activeAlias,
                        flowPhase: nil
                    )
                }

                // Positioned Left Column
                VStack(spacing: leftSpacing) {
                    ForEach(leftNodes) { node in
                        leftRouteNodeCard(node)
                            .frame(height: leftRowH)
                    }
                }
                .frame(width: leftX)
                .position(x: leftX / 2, y: geo.size.height / 2)

                // Positioned Center Castor Hub
                hubCard(autoRouteEnabled: autoRouteEnabled)
                    .frame(width: 144, height: 108)
                    .position(x: hubLeftX + 72, y: hubMidY)

                // Positioned Right Accounts Column
                VStack(spacing: rightSpacing) {
                    if accounts.isEmpty {
                        emptyAccountsNodeCard
                            .frame(height: rightRowH)
                    } else {
                        ForEach(accounts, id: \.alias) { acct in
                            rightAccountNodeCard(acct, isActive: acct.isActive || acct.alias == activeAlias)
                                .frame(height: rightRowH)
                        }
                    }
                }
                .frame(width: max(220, geo.size.width - rightX))
                .position(x: rightX + max(220, geo.size.width - rightX) / 2, y: geo.size.height / 2)
                .animation(ConsoleMotion.page, value: activeAlias)
            }
            .frame(height: canvasHeight)
        }
    }

    private func topologyCanvas(
        leftX: CGFloat,
        hubLeftX: CGFloat,
        hubRightX: CGFloat,
        rightX: CGFloat,
        hubMidY: CGFloat,
        leftStartY: CGFloat,
        rightStartY: CGFloat,
        leftRowH: CGFloat,
        leftSpacing: CGFloat,
        rightRowH: CGFloat,
        rightSpacing: CGFloat,
        leftNodes: [LeftRouteNode],
        accounts: [AccountInfo],
        activeAlias: String?,
        flowPhase: TimeInterval?
    ) -> some View {
        Canvas { context, _ in
            // Left route cards -> Hub
            for (idx, node) in leftNodes.enumerated() {
                let y1 = leftStartY + CGFloat(idx) * (leftRowH + leftSpacing) + leftRowH / 2
                let dx = (hubLeftX - leftX) * 0.52
                var path = Path()
                path.move(to: CGPoint(x: leftX, y: y1))
                path.addCurve(
                    to: CGPoint(x: hubLeftX, y: hubMidY),
                    control1: CGPoint(x: leftX + dx, y: y1),
                    control2: CGPoint(x: hubLeftX - dx, y: hubMidY)
                )
                let tint: Color = node.isExplicitRule ? accountTintColor(for: node.targetAlias ?? "") : ConsolePalette.textMuted
                context.stroke(
                    path,
                    with: .color(tint.opacity(node.isExplicitRule ? 0.65 : 0.32)),
                    style: StrokeStyle(
                        lineWidth: node.isExplicitRule ? 1.5 : 1.0,
                        dash: node.isExplicitRule ? [] : [4, 4]
                    )
                )
                if let flowPhase, node.isExplicitRule {
                    context.stroke(
                        path,
                        with: .color(tint.opacity(0.92)),
                        style: StrokeStyle(
                            lineWidth: 2.2,
                            lineCap: .round,
                            dash: [10, 24],
                            dashPhase: -CGFloat(flowPhase * 34)
                        )
                    )
                }
            }

            // Hub -> Right Google Account cards
            for (idx, acct) in accounts.enumerated() {
                let y2 = rightStartY + CGFloat(idx) * (rightRowH + rightSpacing) + rightRowH / 2
                let dx = (rightX - hubRightX) * 0.52
                var path = Path()
                path.move(to: CGPoint(x: hubRightX, y: hubMidY))
                path.addCurve(
                    to: CGPoint(x: rightX, y: y2),
                    control1: CGPoint(x: hubRightX + dx, y: hubMidY),
                    control2: CGPoint(x: rightX - dx, y: y2)
                )
                let isActive = acct.isActive || acct.alias == activeAlias
                let tint: Color = isActive
                    ? ConsolePalette.accent
                    : (acct.status == "cooldown" ? ConsolePalette.warning : ConsolePalette.textMuted)
                context.stroke(
                    path,
                    with: .color(tint.opacity(isActive ? 0.85 : 0.32)),
                    style: StrokeStyle(
                        lineWidth: isActive ? 1.8 : 1.1,
                        dash: isActive ? [] : [4, 4]
                    )
                )
                if let flowPhase, isActive {
                    context.stroke(
                        path,
                        with: .color(Color.white.opacity(0.65)),
                        style: StrokeStyle(
                            lineWidth: 2.2,
                            lineCap: .round,
                            dash: [10, 24],
                            dashPhase: -CGFloat(flowPhase * 34)
                        )
                    )
                }
            }
        }
    }

    private func leftRouteNodeCard(_ node: LeftRouteNode) -> some View {
        let dotColor = node.targetAlias.map { accountTintColor(for: $0) } ?? ConsolePalette.textMuted
        return HStack(spacing: 9) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(node.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ConsolePalette.textPrimary)
                    .lineLimit(1)
                Text(node.pattern)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(ConsolePalette.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ConsolePalette.subsurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.6)
                )
        )
    }

    private func hubCard(autoRouteEnabled: Bool) -> some View {
        VStack(spacing: 6) {
            Image(nsImage: CastorIconLoader.loadNSImage(preferredFileURL: store.onboardingViewModel.appBundleURL))
                .resizable()
                .interpolation(.high)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text("Castor")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ConsolePalette.textPrimary)

            Text(autoRouteEnabled ? L("Smart Route", zh: "智能调度") : L("Direct", zh: "直连模式"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(autoRouteEnabled ? ConsolePalette.accent : ConsolePalette.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Capsule()
                        .fill(autoRouteEnabled ? ConsolePalette.accent.opacity(0.14) : ConsolePalette.controlFill)
                )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(ConsolePalette.detailCanvas)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.06),
                    radius: 8,
                    y: 3
                )
        )
    }

    private var emptyAccountsNodeCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 18))
                .foregroundStyle(ConsolePalette.textMuted)
            Text(L("No accounts detected — open Gemini & click Sync Accounts", zh: "尚未检测到账号，请打开 Gemini 并点击「同步账号与头像」"))
                .font(.system(size: 12))
                .foregroundStyle(ConsolePalette.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ConsolePalette.subsurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.6)
                )
        )
    }

    @ViewBuilder
    private func rightAccountNodeCard(_ acct: AccountInfo, isActive: Bool) -> some View {
        let name = store.displayName(for: acct.alias)
        let isEditing = store.editingAccountAlias == acct.alias
        let draftBinding = Binding<String>(
            get: { store.accountNicknameDrafts[acct.alias] ?? acct.customNickname ?? "" },
            set: { store.accountNicknameDrafts[acct.alias] = $0 }
        )

        let subtitle: String = {
            var parts: [String] = []
            if let email = acct.email?.trimmingCharacters(in: .whitespacesAndNewlines),
               !email.isEmpty,
               email != name
            {
                parts.append(email)
            }
            parts.append(acct.alias)
            if !acct.authorizedFolders.isEmpty {
                parts.append(L("\(acct.authorizedFolders.count) folders", zh: "\(acct.authorizedFolders.count) 目录"))
            }
            if let cd = acct.cooldownUntil, cd > Date() {
                parts.append(L("Cooldown \(ConsoleDurationFormatter.remaining(until: cd))", zh: "冷却 \(ConsoleDurationFormatter.remaining(until: cd))"))
            }
            return parts.joined(separator: " · ")
        }()

        HStack(spacing: 11) {
            ConsoleAccountMonogram(
                label: name,
                status: isActive ? "active" : acct.status,
                size: 28,
                avatarPath: acct.avatarPath,
                colorSeed: acct.alias
            )

            VStack(alignment: .leading, spacing: 2) {
                if isEditing {
                    HStack(spacing: 6) {
                        TextField(
                            "",
                            text: draftBinding,
                            prompt: Text(L("Nickname", zh: "备注名"))
                        )
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .frame(maxWidth: 160)

                        Button(L("Save", zh: "保存")) {
                            store.saveAccountNickname(alias: acct.alias, nickname: draftBinding.wrappedValue)
                            store.editingAccountAlias = nil
                        }
                        .controlSize(.small)

                        Button(L("Cancel", zh: "取消")) {
                            store.editingAccountAlias = nil
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(ConsolePalette.textSecondary)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ConsolePalette.textPrimary)
                            .lineLimit(1)

                        Button {
                            store.accountNicknameDrafts[acct.alias] = acct.customNickname ?? ""
                            store.editingAccountAlias = acct.alias
                        } label: {
                            Image(systemName: "pencil")
                                .font(.system(size: 10))
                                .foregroundStyle(ConsolePalette.textMuted)
                        }
                        .buttonStyle(.plain)
                        .help(L("Rename account", zh: "修改备注"))
                    }
                }

                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isActive {
                Text(L("Active", zh: "当前使用"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(ConsolePalette.success)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(ConsolePalette.success.opacity(0.14)))
            } else {
                ConsoleActionButton(
                    store.isSwitchingAccount ? L("Switching…", zh: "切换中…") : L("Switch", zh: "切换"),
                    style: .secondary,
                    compact: true,
                    disabled: store.isSwitchingAccount
                ) {
                    store.requestAccountSwitch(targetAlias: acct.alias)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isActive ? ConsolePalette.detailCanvas : ConsolePalette.subsurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            isActive ? ConsolePalette.accent.opacity(0.75) : ConsolePalette.controlBorder,
                            lineWidth: isActive ? 1.15 : 0.6
                        )
                )
        )
    }

    private func metricItem(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .foregroundStyle(ConsolePalette.textPrimary)
                .monospacedDigit()
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(ConsolePalette.textMuted)
        }
    }

    // MARK: - Directory Routing Rules Card

    private func routingRulesCard(accounts: [AccountInfo], routes: [AccountRouteRule]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("DIRECTORY ROUTING RULES", zh: "目录路由规则"))
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(ConsolePalette.textMuted)
                Spacer()
                Text(L("Longest prefix match wins", zh: "按最长路径前缀自动匹配"))
                    .font(.system(size: 11))
                    .foregroundStyle(ConsolePalette.textMuted)
            }

            VStack(spacing: 0) {
                ForEach(Array(routes.enumerated()), id: \.element.id) { idx, rule in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(accountTintColor(for: rule.accountAlias))
                            .frame(width: 7, height: 7)

                        Text(rule.pattern)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(ConsolePalette.textPrimary)
                            .lineLimit(1)

                        Spacer()

                        Picker(
                            "",
                            selection: Binding(
                                get: { rule.accountAlias },
                                set: { store.updateAccountRoute(id: rule.id, accountAlias: $0) }
                            )
                        ) {
                            ForEach(accounts, id: \.alias) { acct in
                                Text(store.displayName(for: acct.alias)).tag(acct.alias)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 190)

                        ConsoleToolbarIconButton(
                            systemName: "trash",
                            help: L("Remove rule", zh: "删除规则"),
                            tint: ConsolePalette.textMuted
                        ) {
                            store.removeAccountRoute(id: rule.id)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    ConsoleHairline()
                }

                // Inline Add Rule Row
                HStack(spacing: 10) {
                    TextField(
                        "",
                        text: $store.newRoutePattern,
                        prompt: Text(L("~/code/project or prefix*", zh: "~/code/project 或路径前缀*"))
                    )
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))

                    let fallbackAlias = accounts.first?.alias ?? "user1"
                    Picker(
                        "",
                        selection: Binding(
                            get: { store.newRouteAccount.isEmpty ? fallbackAlias : store.newRouteAccount },
                            set: { store.newRouteAccount = $0 }
                        )
                    ) {
                        ForEach(accounts, id: \.alias) { acct in
                            Text(store.displayName(for: acct.alias)).tag(acct.alias)
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 170)

                    ConsoleActionButton(
                        L("Add Rule", zh: "添加规则"),
                        icon: "plus",
                        style: .secondary,
                        compact: true,
                        disabled: store.newRoutePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || accounts.isEmpty || store.isUpdatingAccountsConfig
                    ) {
                        let target = store.newRouteAccount.isEmpty ? fallbackAlias : store.newRouteAccount
                        store.addAccountRoute(pattern: store.newRoutePattern, accountAlias: target)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(ConsolePalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(ConsolePalette.controlBorder, lineWidth: 0.75)
                    )
            )
        }
    }

    private func accountTintColor(for alias: String) -> Color {
        var hash: UInt64 = 5381
        for byte in alias.lowercased().utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let palette: [Color] = [
            Color(nsColor: .systemBlue),
            Color(nsColor: .systemTeal),
            Color(nsColor: .systemIndigo),
            Color(nsColor: .systemOrange),
            Color(nsColor: .systemPurple),
            Color(nsColor: .systemGreen),
        ]
        return palette[Int(hash % UInt64(palette.count))]
    }
}
