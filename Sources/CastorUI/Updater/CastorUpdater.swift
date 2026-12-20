import AppKit
import CastorProtocol
import CryptoKit
import Darwin
import Foundation
import Security

public struct UpdateSemver: Comparable, Sendable, Equatable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public init(major: Int, minor: Int, patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public init?(_ raw: String) {
        var working = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasPrefix("v") || working.hasPrefix("V") {
            working.removeFirst()
        }
        if let dash = working.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            working = String(working[..<dash])
        }
        let parts = working.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard !part.isEmpty, let v = Int(part), v >= 0 else { return nil }
            nums.append(v)
        }
        self.major = nums[0]
        self.minor = nums.count > 1 ? nums[1] : 0
        self.patch = nums.count > 2 ? nums[2] : 0
    }

    public static func < (lhs: UpdateSemver, rhs: UpdateSemver) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        return lhs.patch < rhs.patch
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        guard let c = UpdateSemver(candidate), let cur = UpdateSemver(current) else {
            return false
        }
        return c > cur
    }
}

public struct UpdateReleaseInfo: Sendable, Equatable {
    public let version: String
    public let tagName: String
    public let htmlURL: URL
    public let notes: String
    public let dmgURL: URL?
    public let dmgSize: Int64?
    public let sha256: String?
    public let sha256URL: URL?

    public init(
        version: String,
        tagName: String,
        htmlURL: URL,
        notes: String,
        dmgURL: URL?,
        dmgSize: Int64?,
        sha256: String?,
        sha256URL: URL?
    ) {
        self.version = version
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.notes = notes
        self.dmgURL = dmgURL
        self.dmgSize = dmgSize
        self.sha256 = sha256
        self.sha256URL = sha256URL
    }
}

public enum UpdateInstallability: Sendable, Equatable {
    case inPlaceAppBundle(URL)
    case readOnlyVolume(URL)
    case nonWritableFolder(URL)
    case nonAppBinary

    public var canInstallInPlace: Bool {
        if case .inPlaceAppBundle = self {
            return true
        }
        return false
    }
}

public enum UpdateStage: Sendable, Equatable {
    case downloading
    case verifying
    case extracting
    case installing

    public var localizedLabel: String {
        switch self {
        case .downloading:
            return L("Downloading update…", zh: "正在下载更新…")
        case .verifying:
            return L("Verifying SHA-256 & signature…", zh: "正在校验 SHA-256 与签名…")
        case .extracting:
            return L("Unpacking Castor.app…", zh: "正在解包 Castor.app…")
        case .installing:
            return L("Installing update…", zh: "正在安装更新…")
        }
    }
}

public enum UpdateState: Sendable, Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(UpdateReleaseInfo)
    case downloading(UpdateReleaseInfo, progress: Double, stage: UpdateStage)
    case readyToRestart(UpdateReleaseInfo)
    case error(message: String, canRetry: Bool)
}

@MainActor
public final class CastorUpdater: ObservableObject {
    public nonisolated static let repo = "Cluas/castor"
    public static let autoCheckDefaultsKey = "castor.autoCheckUpdates"
    public static let dismissedVersionDefaultsKey = "castor.dismissedUpdateVersion"
    public static let checkIntervalSec: TimeInterval = 6 * 3600

    @Published public var state: UpdateState = .idle {
        didSet {
            onStateChanged?(state)
        }
    }
    @Published public var autoCheckEnabled: Bool
    @Published public var dismissedVersion: String?

    public let isSnapshot: Bool
    public let currentVersion: String
    public let installability: UpdateInstallability
    public var onStateChanged: ((UpdateState) -> Void)?

    private var initialCheckTask: Task<Void, Never>?
    private var periodicTimer: Timer?
    private var activeTask: Task<Void, Never>?

    public init(
        currentVersion: String = CastorVersion.appVersion,
        isSnapshot: Bool = false,
        bundleURL: URL = Bundle.main.bundleURL
    ) {
        self.currentVersion = currentVersion
        self.isSnapshot = isSnapshot

        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.autoCheckDefaultsKey) == nil {
            self.autoCheckEnabled = true
        } else {
            self.autoCheckEnabled = defaults.bool(forKey: Self.autoCheckDefaultsKey)
        }
        self.dismissedVersion = defaults.string(forKey: Self.dismissedVersionDefaultsKey)

        let writable: Bool = {
            guard bundleURL.pathExtension == "app" else { return false }
            let parent = bundleURL.deletingLastPathComponent().path
            return FileManager.default.isWritableFile(atPath: parent)
        }()
        self.installability = Self.detectInstallability(bundleURL: bundleURL, isWritable: writable)
    }

    public var shouldShowSidebarPill: Bool {
        switch state {
        case .available(let rel):
            return dismissedVersion != rel.version
        case .downloading, .readyToRestart:
            return true
        case .idle, .checking, .upToDate, .error:
            return false
        }
    }

    public func setAutoCheckEnabled(_ enabled: Bool) {
        autoCheckEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.autoCheckDefaultsKey)
        if enabled {
            startPeriodicTimerIfNeeded()
        } else {
            periodicTimer?.invalidate()
            periodicTimer = nil
            initialCheckTask?.cancel()
            initialCheckTask = nil
        }
    }

    public func start() {
        guard !isSnapshot else { return }
        guard ProcessInfo.processInfo.environment["CASTOR_NO_AUTO_UPDATE"] != "1" else { return }
        guard autoCheckEnabled else { return }

        if initialCheckTask == nil {
            initialCheckTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard self.autoCheckEnabled else { return }
                self.checkForUpdates(manual: false)
            }
        }
        startPeriodicTimerIfNeeded()
    }

    public func stop() {
        initialCheckTask?.cancel()
        initialCheckTask = nil
        periodicTimer?.invalidate()
        periodicTimer = nil
        activeTask?.cancel()
        activeTask = nil
    }

    private func startPeriodicTimerIfNeeded() {
        guard !isSnapshot, autoCheckEnabled, periodicTimer == nil else { return }
        let timer = Timer(timeInterval: Self.checkIntervalSec, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForUpdates(manual: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        periodicTimer = timer
    }

    public func dismissBanner(for version: String) {
        dismissedVersion = version
        UserDefaults.standard.set(version, forKey: Self.dismissedVersionDefaultsKey)
    }

    public func checkForUpdates(manual: Bool) {
        guard !isSnapshot else { return }

        switch state {
        case .checking, .downloading, .readyToRestart:
            return
        case .idle, .upToDate, .available, .error:
            break
        }

        if manual {
            UserDefaults.standard.removeObject(forKey: Self.dismissedVersionDefaultsKey)
            dismissedVersion = nil
        }

        let priorState = state
        let curVer = currentVersion
        state = .checking

        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            let arch = Self.hostArch()
            let result: Result<UpdateReleaseInfo, Error> = await Task.detached(priority: .utility) {
                do {
                    let info = try await Self.fetchLatestRelease(currentVersion: curVer, arch: arch)
                    return .success(info)
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, !Task.isCancelled else { return }

            switch result {
            case .success(let info):
                if UpdateSemver.isNewer(info.version, than: curVer) {
                    self.state = .available(info)
                } else {
                    self.state = .upToDate(checkedAt: Date())
                }
            case .failure(let error):
                if manual {
                    self.state = .error(message: error.localizedDescription, canRetry: true)
                } else {
                    self.state = priorState == .checking ? .idle : priorState
                }
            }
        }
    }

    public func downloadAndInstallUpdate() {
        guard !isSnapshot else { return }

        let targetRel: UpdateReleaseInfo?
        switch state {
        case .available(let rel):
            targetRel = rel
        case .error:
            checkForUpdates(manual: true)
            return
        default:
            targetRel = nil
        }
        guard let rel = targetRel else { return }

        guard case .inPlaceAppBundle(let appURL) = installability else {
            openReleasePage(rel.htmlURL)
            return
        }

        guard let dmgURL = rel.dmgURL else {
            openReleasePage(rel.htmlURL)
            return
        }

        let fallbackSHAURL = rel.sha256URL ?? Self.defaultSHA256URL(tagName: rel.tagName, dmgURL: dmgURL)
        let preknownSHA = rel.sha256
        state = .downloading(rel, progress: 0.02, stage: .downloading)

        activeTask?.cancel()
        activeTask = Task { @MainActor [weak self] in
            let report: @Sendable (Double, UpdateStage) -> Void = { [weak self] progress, stage in
                Task { @MainActor [weak self] in
                    guard let self, !Task.isCancelled else { return }
                    self.state = .downloading(rel, progress: progress, stage: stage)
                }
            }
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    try await Self.performDownloadVerifySwap(
                        dmgURL: dmgURL,
                        expectedSHA256: preknownSHA,
                        sha256URL: fallbackSHAURL,
                        appURL: appURL,
                        onProgress: report
                    )
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value

            guard let self, !Task.isCancelled else { return }

            switch result {
            case .success:
                self.state = .readyToRestart(rel)
            case .failure(let error):
                self.state = .error(message: error.localizedDescription, canRetry: true)
            }
        }
    }

    public func restartIntoUpdatedApp() {
        guard !isSnapshot else { return }
        guard case .inPlaceAppBundle(let appURL) = installability else {
            openReleasePage()
            return
        }

        let oldPid = ProcessInfo.processInfo.processIdentifier
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            "-c",
            "while kill -0 \"$2\" 2>/dev/null; do sleep 0.1; done; open \"$1\"",
            "_",
            appURL.path,
            "\(oldPid)",
        ]
        do {
            try process.run()
        } catch {
            state = .error(message: error.localizedDescription, canRetry: false)
            return
        }
        NSApp.terminate(nil)
    }

    public func openReleasePage(_ explicitURL: URL? = nil) {
        guard !isSnapshot else { return }
        let target: URL
        if let explicitURL {
            target = explicitURL
        } else {
            switch state {
            case .available(let rel), .readyToRestart(let rel):
                target = rel.htmlURL
            case .downloading(let rel, _, _):
                target = rel.htmlURL
            default:
                target = URL(string: "https://github.com/\(Self.repo)/releases")!
            }
        }
        NSWorkspace.shared.open(target)
    }

    public func copyBrewUpgradeCommand() -> String {
        let cmd = "brew upgrade --cask castor"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
        return cmd
    }

    // MARK: - Pure Parsers (Unit-Tested)

    public nonisolated static func detectInstallability(bundleURL: URL, isWritable: Bool) -> UpdateInstallability {
        guard bundleURL.pathExtension == "app" else {
            return .nonAppBinary
        }
        let path = bundleURL.standardizedFileURL.path
        if path.hasPrefix("/Volumes/") {
            return .readOnlyVolume(bundleURL)
        }
        if !isWritable {
            return .nonWritableFolder(bundleURL)
        }
        return .inPlaceAppBundle(bundleURL)
    }

    public nonisolated static func parseTagFromRedirectURL(_ url: URL) -> String? {
        let comps = url.pathComponents
        if let tagIdx = comps.firstIndex(of: "tag"), tagIdx + 1 < comps.count {
            let tag = comps[tagIdx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            return tag.isEmpty ? nil : tag
        }
        return nil
    }

    public nonisolated static func parseSHA256Text(_ text: String) -> String? {
        for rawToken in text.components(separatedBy: CharacterSet.whitespacesAndNewlines) {
            let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.count == 64, trimmed.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) {
                return trimmed
            }
        }
        return nil
    }

    public nonisolated static func parseGitHubReleaseJSON(_ data: Data, arch: String = "arm64") throws -> UpdateReleaseInfo {
        struct GHAsset: Decodable {
            let name: String
            let browser_download_url: String
            let size: Int64?
            let digest: String?
        }
        struct GHRelease: Decodable {
            let tag_name: String
            let html_url: String
            let body: String?
            let assets: [GHAsset]
        }

        let decoded = try JSONDecoder().decode(GHRelease.self, from: data)
        let tag = decoded.tag_name.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        guard UpdateSemver(version) != nil else {
            throw NSError(
                domain: "CastorUpdater",
                code: 101,
                userInfo: [NSLocalizedDescriptionKey: L("Invalid release version: \(tag)", zh: "无效的发布版本号：\(tag)")]
            )
        }
        guard let htmlURL = URL(string: decoded.html_url) else {
            throw NSError(
                domain: "CastorUpdater",
                code: 102,
                userInfo: [NSLocalizedDescriptionKey: L("Invalid release URL", zh: "无效的发布页面地址")]
            )
        }

        let expectedDmgName = "Castor-\(version)-\(arch).dmg"
        let dmgAsset = decoded.assets.first(where: { $0.name == expectedDmgName })
            ?? decoded.assets.first(where: { $0.name.hasSuffix(".dmg") && $0.name.contains(arch) })
            ?? decoded.assets.first(where: { $0.name.hasSuffix(".dmg") })

        let dmgURL = dmgAsset.flatMap { URL(string: $0.browser_download_url) }

        var shaHex: String?
        if let rawDigest = dmgAsset?.digest?.trimmingCharacters(in: .whitespacesAndNewlines), !rawDigest.isEmpty {
            let candidate = rawDigest.hasPrefix("sha256:") ? String(rawDigest.dropFirst("sha256:".count)) : rawDigest
            shaHex = parseSHA256Text(candidate)
        }

        let shaName = (dmgAsset?.name ?? expectedDmgName) + ".sha256"
        let shaAsset = decoded.assets.first(where: { $0.name == shaName })
            ?? decoded.assets.first(where: { $0.name.hasSuffix(".dmg.sha256") })
        let shaURL = shaAsset.flatMap { URL(string: $0.browser_download_url) }

        return UpdateReleaseInfo(
            version: version,
            tagName: tag,
            htmlURL: htmlURL,
            notes: decoded.body ?? "",
            dmgURL: dmgURL,
            dmgSize: dmgAsset?.size,
            sha256: shaHex,
            sha256URL: shaURL
        )
    }

    // MARK: - Network & Atomic Bundle Swap Helpers

    private nonisolated static func hostArch() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }

    private nonisolated static func defaultSHA256URL(tagName: String, dmgURL: URL) -> URL {
        URL(string: dmgURL.absoluteString + ".sha256")
            ?? URL(string: "https://github.com/\(repo)/releases/download/\(tagName)/\(dmgURL.lastPathComponent).sha256")!
    }

    private nonisolated static func fetchLatestRelease(currentVersion: String, arch: String) async throws -> UpdateReleaseInfo {
        let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        var req = URLRequest(url: apiURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Castor/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 200 {
                    return try parseGitHubReleaseJSON(data, arch: arch)
                }
                if http.statusCode == 403 || http.statusCode == 429 || http.statusCode >= 500 {
                    return try await fetchLatestViaHTMLRedirect(currentVersion: currentVersion, arch: arch)
                }
                throw NSError(
                    domain: "CastorUpdater",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: L("Update check failed (HTTP \(http.statusCode))", zh: "检查更新失败 (HTTP \(http.statusCode))")]
                )
            }
            return try parseGitHubReleaseJSON(data, arch: arch)
        } catch {
            if let fallback = try? await fetchLatestViaHTMLRedirect(currentVersion: currentVersion, arch: arch) {
                return fallback
            }
            throw error
        }
    }

    private nonisolated static func fetchLatestViaHTMLRedirect(currentVersion: String, arch: String) async throws -> UpdateReleaseInfo {
        let webLatest = URL(string: "https://github.com/\(repo)/releases/latest")!
        var req = URLRequest(url: webLatest, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15.0)
        req.setValue("Castor/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: req)
        guard let finalURL = response.url, let tag = parseTagFromRedirectURL(finalURL) else {
            throw NSError(
                domain: "CastorUpdater",
                code: 103,
                userInfo: [NSLocalizedDescriptionKey: L("Unable to read latest GitHub release", zh: "无法获取 GitHub 最新发布版本")]
            )
        }
        let version = tag.hasPrefix("v") || tag.hasPrefix("V") ? String(tag.dropFirst()) : tag
        guard UpdateSemver(version) != nil else {
            throw NSError(
                domain: "CastorUpdater",
                code: 104,
                userInfo: [NSLocalizedDescriptionKey: L("Invalid release tag: \(tag)", zh: "无效的版本标签：\(tag)")]
            )
        }
        let dmgName = "Castor-\(version)-\(arch).dmg"
        let base = "https://github.com/\(repo)/releases/download/\(tag)/"
        return UpdateReleaseInfo(
            version: version,
            tagName: tag,
            htmlURL: finalURL,
            notes: "",
            dmgURL: URL(string: base + dmgName),
            dmgSize: nil,
            sha256: nil,
            sha256URL: URL(string: base + dmgName + ".sha256")
        )
    }

    private nonisolated static func performDownloadVerifySwap(
        dmgURL: URL,
        expectedSHA256: String?,
        sha256URL: URL,
        appURL: URL,
        onProgress: @escaping @Sendable (Double, UpdateStage) -> Void
    ) async throws {
        let resolvedSHA: String
        if let expectedSHA256, let parsed = parseSHA256Text(expectedSHA256) {
            resolvedSHA = parsed
        } else {
            var shaReq = URLRequest(url: sha256URL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20.0)
            shaReq.setValue("Castor-Updater", forHTTPHeaderField: "User-Agent")
            let (shaData, shaResp) = try await URLSession.shared.data(for: shaReq)
            if let http = shaResp as? HTTPURLResponse, http.statusCode != 200 {
                throw NSError(
                    domain: "CastorUpdater",
                    code: http.statusCode,
                    userInfo: [NSLocalizedDescriptionKey: L("Could not fetch SHA-256 checksum (HTTP \(http.statusCode))", zh: "无法获取 SHA-256 校验文件 (HTTP \(http.statusCode))")]
                )
            }
            guard let shaText = String(data: shaData, encoding: .utf8),
                  let parsed = parseSHA256Text(shaText) else {
                throw NSError(
                    domain: "CastorUpdater",
                    code: 105,
                    userInfo: [NSLocalizedDescriptionKey: L("Invalid SHA-256 checksum file", zh: "SHA-256 校验文件格式无效")]
                )
            }
            resolvedSHA = parsed
        }

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("castor-update-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let dmgPath = tempRoot.appendingPathComponent(dmgURL.lastPathComponent, isDirectory: false)
        var req = URLRequest(url: dmgURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 300.0)
        req.setValue("Castor-Updater", forHTTPHeaderField: "User-Agent")

        let (asyncBytes, resp) = try await URLSession.shared.bytes(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(
                domain: "CastorUpdater",
                code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey: L("Download failed (HTTP \(http.statusCode))", zh: "安装包下载失败 (HTTP \(http.statusCode))")]
            )
        }

        let totalExpected = resp.expectedContentLength > 0 ? resp.expectedContentLength : 0
        fm.createFile(atPath: dmgPath.path, contents: nil)
        let handle = try FileHandle(forWritingTo: dmgPath)
        defer { try? handle.close() }

        var hasher = SHA256()
        var buffer: [UInt8] = []
        buffer.reserveCapacity(65_536)
        var downloaded: Int64 = 0
        var lastReported: Double = 0

        for try await byte in asyncBytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 65_536 {
                let chunk = Data(buffer)
                hasher.update(data: chunk)
                try handle.write(contentsOf: chunk)
                downloaded += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)

                if totalExpected > 0 {
                    let frac = min(0.84, max(0.03, Double(downloaded) / Double(totalExpected) * 0.84))
                    if frac - lastReported >= 0.02 {
                        lastReported = frac
                        onProgress(frac, .downloading)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            let chunk = Data(buffer)
            hasher.update(data: chunk)
            try handle.write(contentsOf: chunk)
        }
        try handle.close()

        onProgress(0.86, .verifying)
        let digest = hasher.finalize()
        let actualHex = digest.map { String(format: "%02x", $0) }.joined()
        guard actualHex == resolvedSHA else {
            throw NSError(
                domain: "CastorUpdater",
                code: 106,
                userInfo: [NSLocalizedDescriptionKey: L("SHA-256 verification failed", zh: "安装包 SHA-256 校验未通过")]
            )
        }

        onProgress(0.90, .extracting)
        let mountDir = tempRoot.appendingPathComponent("mnt", isDirectory: true)
        try fm.createDirectory(at: mountDir, withIntermediateDirectories: true)

        let attachOut = try runTool("/usr/bin/hdiutil", args: ["attach", dmgPath.path, "-nobrowse", "-readonly", "-mountpoint", mountDir.path])
        guard attachOut.exitCode == 0 else {
            throw NSError(
                domain: "CastorUpdater",
                code: 107,
                userInfo: [NSLocalizedDescriptionKey: L("Failed to mount update image", zh: "挂载更新镜像失败")]
            )
        }
        defer {
            _ = try? runTool("/usr/bin/hdiutil", args: ["detach", mountDir.path, "-quiet", "-force"])
        }

        let mountedApp = mountDir.appendingPathComponent("Castor.app", isDirectory: true)
        guard fm.fileExists(atPath: mountedApp.path) else {
            throw NSError(
                domain: "CastorUpdater",
                code: 108,
                userInfo: [NSLocalizedDescriptionKey: L("Castor.app missing in update image", zh: "更新镜像内未找到 Castor.app")]
            )
        }

        let parentDir = appURL.deletingLastPathComponent()
        let shortId = String(UUID().uuidString.prefix(8))
        let stagedApp = parentDir.appendingPathComponent(".Castor.app.update-\(shortId)", isDirectory: true)
        if fm.fileExists(atPath: stagedApp.path) {
            try? fm.removeItem(at: stagedApp)
        }

        let dittoOut = try runTool("/usr/bin/ditto", args: [mountedApp.path, stagedApp.path])
        guard dittoOut.exitCode == 0 else {
            try? fm.removeItem(at: stagedApp)
            throw NSError(
                domain: "CastorUpdater",
                code: 109,
                userInfo: [NSLocalizedDescriptionKey: L("Failed to unpack Castor.app", zh: "解压新版 Castor.app 失败")]
            )
        }

        onProgress(0.94, .verifying)
        let verifyOut = try runTool("/usr/bin/codesign", args: ["--verify", "--deep", "--strict", stagedApp.path])
        guard verifyOut.exitCode == 0 else {
            try? fm.removeItem(at: stagedApp)
            throw NSError(
                domain: "CastorUpdater",
                code: 110,
                userInfo: [NSLocalizedDescriptionKey: L("Update bundle signature verification failed", zh: "新版应用包签名校验未通过")]
            )
        }

        onProgress(0.97, .installing)
        let oldSig = codeSignSummary(for: appURL)
        let newSig = codeSignSummary(for: stagedApp)
        if shouldResetAccessibilityTCC(old: oldSig, new: newSig) {
            _ = try? runTool("/usr/bin/tccutil", args: ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "dev.castor.app"])
        }

        let swapRc = stagedApp.path.withCString { stagedPtr in
            appURL.path.withCString { targetPtr in
                renamex_np(stagedPtr, targetPtr, UInt32(RENAME_SWAP))
            }
        }
        guard swapRc == 0 else {
            let errNo = errno
            try? fm.removeItem(at: stagedApp)
            throw NSError(
                domain: "CastorUpdater",
                code: Int(errNo),
                userInfo: [NSLocalizedDescriptionKey: L("Failed to swap application bundle (errno \(errNo))", zh: "替换应用包失败 (errno \(errNo))")]
            )
        }

        // Remove the old bundle (now sitting at stagedApp after RENAME_SWAP).
        try? fm.removeItem(at: stagedApp)

        // Kickstart background LaunchAgent daemon if loaded so daemon version stays synced.
        let uid = getuid()
        let daemonCheck = try? runTool("/bin/launchctl", args: ["print", "gui/\(uid)/dev.castor.daemon"])
        if daemonCheck?.exitCode == 0 {
            _ = try? runTool("/bin/launchctl", args: ["kickstart", "-k", "gui/\(uid)/dev.castor.daemon"])
        }

        onProgress(1.0, .installing)
    }

    private nonisolated static func runTool(_ path: String, args: [String]) throws -> (exitCode: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    public struct CodeSignSummary: Sendable, Equatable {
        public let isAdHoc: Bool
        public let cdHash: String?
        public let designatedRequirement: String?

        public init(isAdHoc: Bool, cdHash: String?, designatedRequirement: String?) {
            self.isAdHoc = isAdHoc
            self.cdHash = cdHash
            self.designatedRequirement = designatedRequirement
        }
    }

    public nonisolated static func shouldResetAccessibilityTCC(old: CodeSignSummary, new: CodeSignSummary) -> Bool {
        if let oldDR = old.designatedRequirement, let newDR = new.designatedRequirement {
            return oldDR != newDR
        }
        return new.isAdHoc && old.cdHash != new.cdHash
    }

    private nonisolated static func codeSignSummary(for appURL: URL) -> CodeSignSummary {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(appURL as CFURL, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return CodeSignSummary(isAdHoc: true, cdHash: nil, designatedRequirement: nil)
        }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else {
            return CodeSignSummary(isAdHoc: true, cdHash: nil, designatedRequirement: nil)
        }
        let flags: UInt32
        if let raw = dict[kSecCodeInfoFlags as String] as? UInt32 {
            flags = raw
        } else if let num = dict[kSecCodeInfoFlags as String] as? NSNumber {
            flags = num.uint32Value
        } else {
            flags = 0
        }
        let isAdHoc = (flags & 0x0002) != 0
        let cdHash = (dict[kSecCodeInfoUnique as String] as? Data)?.map { String(format: "%02x", $0) }.joined()

        var req: SecRequirement?
        var reqCFStr: CFString?
        let drString: String?
        if SecCodeCopyDesignatedRequirement(code, [], &req) == errSecSuccess,
           let req,
           SecRequirementCopyString(req, [], &reqCFStr) == errSecSuccess,
           let rawReq = reqCFStr as String? {
            let trimmed = rawReq.trimmingCharacters(in: .whitespacesAndNewlines)
            drString = trimmed.isEmpty ? nil : trimmed
        } else {
            drString = nil
        }

        return CodeSignSummary(isAdHoc: isAdHoc, cdHash: cdHash, designatedRequirement: drString)
    }
}
