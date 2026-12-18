import Foundation

public enum CastorErrorCode: String, Codable, Sendable, CaseIterable {
    case tccDenied = "ERR_TCC_DENIED"
    case screenLocked = "ERR_SCREEN_LOCKED"
    case displayAsleep = "ERR_DISPLAY_ASLEEP"
    case geminiNotInstalled = "ERR_GEMINI_NOT_INSTALLED"
    case geminiNotRunning = "ERR_GEMINI_NOT_RUNNING"
    case windowUnavailable = "ERR_WINDOW_UNAVAILABLE"
    case unmountedDir = "ERR_UNMOUNTED_DIR"
    case poolExhausted = "ERR_POOL_EXHAUSTED"
    case maybeSent = "ERR_MAYBE_SENT"
    case convUnhealthy = "ERR_CONV_UNHEALTHY"
    case convLost = "ERR_CONV_LOST"
    case modelUnavailable = "ERR_MODEL_UNAVAILABLE"
    case invalidArgs = "ERR_INVALID_ARGS"
    case notFound = "ERR_NOT_FOUND"
    case timeout = "ERR_TIMEOUT"
    case cancelled = "ERR_CANCELLED"
    case daemonUnavailable = "ERR_DAEMON_UNAVAILABLE"
    case internalError = "ERR_INTERNAL"
}

public struct CastorError: Error, Codable, Sendable, Equatable {
    public var code: CastorErrorCode
    public var message: String
    public var retryable: Bool
    public var remediation: String?
    public var details: [String: String]?

    public init(
        code: CastorErrorCode,
        message: String,
        retryable: Bool = false,
        remediation: String? = nil,
        details: [String: String]? = nil
    ) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.remediation = remediation
        self.details = details
    }
}
