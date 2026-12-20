import Darwin
import Foundation
import Security

public enum LANBindMode: String, Codable, Sendable, CaseIterable, Equatable {
    case allInterfaces = "all"
    case loopbackOnly = "loopback"
}

public struct LANConfig: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var port: UInt16
    public var bindMode: LANBindMode
    public var token: String
    public var allowedFolders: [String]
    public var defaultWorkspaceDir: String?
    public var advertiseBonjour: Bool

    public init(
        enabled: Bool = false,
        port: UInt16 = 17890,
        bindMode: LANBindMode = .allInterfaces,
        token: String = "",
        allowedFolders: [String] = [],
        defaultWorkspaceDir: String? = nil,
        advertiseBonjour: Bool = true
    ) {
        self.enabled = enabled
        self.port = port
        self.bindMode = bindMode
        self.token = token
        self.allowedFolders = allowedFolders
        self.defaultWorkspaceDir = defaultWorkspaceDir
        self.advertiseBonjour = advertiseBonjour
    }
}

public struct LANStatusResult: Codable, Sendable, Equatable {
    public var config: LANConfig
    public var running: Bool
    public var listeningPort: UInt16?
    public var lanAddresses: [String]
    public var hostname: String?
    public var activeSessionCount: Int
    public var lastError: String?

    public init(
        config: LANConfig,
        running: Bool,
        listeningPort: UInt16? = nil,
        lanAddresses: [String] = [],
        hostname: String? = nil,
        activeSessionCount: Int = 0,
        lastError: String? = nil
    ) {
        self.config = config
        self.running = running
        self.listeningPort = listeningPort
        self.lanAddresses = lanAddresses
        self.hostname = hostname
        self.activeSessionCount = activeSessionCount
        self.lastError = lastError
    }
}

public struct LANUpdateParams: Codable, Sendable, Equatable {
    public var enabled: Bool?
    public var port: UInt16?
    public var bindMode: LANBindMode?
    public var allowedFolders: [String]?
    public var defaultWorkspaceDir: String?
    public var clearDefaultWorkspace: Bool?
    public var advertiseBonjour: Bool?
    public var rotateToken: Bool?

    public init(
        enabled: Bool? = nil,
        port: UInt16? = nil,
        bindMode: LANBindMode? = nil,
        allowedFolders: [String]? = nil,
        defaultWorkspaceDir: String? = nil,
        clearDefaultWorkspace: Bool? = nil,
        advertiseBonjour: Bool? = nil,
        rotateToken: Bool? = nil
    ) {
        self.enabled = enabled
        self.port = port
        self.bindMode = bindMode
        self.allowedFolders = allowedFolders
        self.defaultWorkspaceDir = defaultWorkspaceDir
        self.clearDefaultWorkspace = clearDefaultWorkspace
        self.advertiseBonjour = advertiseBonjour
        self.rotateToken = rotateToken
    }
}

public enum LANConfigStore {
    public static func load(from url: URL = CastorPaths.lanConfigPath()) -> LANConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? CDPCodec.decoder.decode(LANConfig.self, from: data) else {
            return LANConfig()
        }
        return config
    }

    public static func save(_ config: LANConfig, to url: URL = CastorPaths.lanConfigPath()) throws {
        let fm = FileManager.default
        let parentDir = url.deletingLastPathComponent()
        if !fm.fileExists(atPath: parentDir.path) {
            try fm.createDirectory(
                at: parentDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0A)
        try data.write(to: url, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if status != errSecSuccess {
            for idx in bytes.indices {
                bytes[idx] = UInt8.random(in: 0...255)
            }
        }
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        return "cst_\(hex)"
    }

    public static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        let maxCount = max(a.count, b.count)
        var diff: UInt8 = a.count == b.count ? 0 : 1
        for i in 0..<maxCount {
            let ca = i < a.count ? a[i] : 0
            let cb = i < b.count ? b[i] : 0
            diff |= (ca ^ cb)
        }
        return diff == 0
    }

    public static func normalizeFolderRoot(_ path: String) -> String {
        let canon = CastorPaths.canonicalPath(path)
        if canon.count > 1 && canon.hasSuffix("/") {
            return String(canon.dropLast())
        }
        return canon
    }

    public static func isPathAllowed(_ candidateDir: String, allowedFolders: [String]) -> Bool {
        let trimmed = candidateDir.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !allowedFolders.isEmpty else {
            return false
        }
        let cand = normalizeFolderRoot(trimmed)
        for rawRoot in allowedFolders {
            let rootTrimmed = rawRoot.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rootTrimmed.isEmpty else { continue }
            let root = normalizeFolderRoot(rootTrimmed)
            if root == "/" {
                return true
            }
            if cand == root || cand.hasPrefix(root + "/") {
                return true
            }
        }
        return false
    }

    public static func detectLANAddresses() -> [String] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else {
            return []
        }
        defer { freeifaddrs(ifaddr) }

        var preferred: [String] = []
        var secondary: [String] = []
        var seen = Set<String>()

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            guard let sa = current.pointee.ifa_addr else { continue }
            guard sa.pointee.sa_family == UInt8(AF_INET) else { continue }

            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isRunning = (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            guard isUp && isRunning && !isLoopback else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let rc = getnameinfo(
                sa,
                socklen_t(sa.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard rc == 0 else { continue }
            let ipLen = hostBuffer.firstIndex(of: 0) ?? hostBuffer.count
            let ip = String(decoding: hostBuffer[..<ipLen].map { UInt8(bitPattern: $0) }, as: UTF8.self)
            guard !ip.isEmpty, !ip.hasPrefix("169.254."), seen.insert(ip).inserted else { continue }

            let ifName = current.pointee.ifa_name.map { String(cString: $0) } ?? ""
            if ifName.hasPrefix("en") {
                preferred.append(ip)
            } else {
                secondary.append(ip)
            }
        }

        return preferred + secondary
    }

    public static func localHostname() -> String? {
        let trimmed = ProcessInfo.processInfo.hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
