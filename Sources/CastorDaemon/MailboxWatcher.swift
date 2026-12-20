import CastorProtocol
import Darwin
import Dispatch
import Foundation
import os

public struct MailboxPaths: Sendable, Equatable {
    public let mailboxDir: URL
    public let taskJsonURL: URL
    public let briefURL: URL
    public let inboxURL: URL
    public let eventsURL: URL
    public let resultURL: URL
    public let doneURL: URL
    public let relTaskJson: String
    public let relInboxJsonl: String
    public let relResultMd: String
    public let relDoneJson: String

    public init(
        mailboxDir: URL,
        taskJsonURL: URL,
        briefURL: URL,
        inboxURL: URL,
        eventsURL: URL,
        resultURL: URL,
        doneURL: URL,
        relTaskJson: String,
        relInboxJsonl: String,
        relResultMd: String? = nil,
        relDoneJson: String
    ) {
        self.mailboxDir = mailboxDir
        self.taskJsonURL = taskJsonURL
        self.briefURL = briefURL
        self.inboxURL = inboxURL
        self.eventsURL = eventsURL
        self.resultURL = resultURL
        self.doneURL = doneURL
        self.relTaskJson = relTaskJson
        self.relInboxJsonl = relInboxJsonl
        if let relResultMd {
            self.relResultMd = relResultMd
        } else {
            self.relResultMd = relDoneJson.hasSuffix("/done.json")
                ? String(relDoneJson.dropLast("done.json".count)) + "result.md"
                : "result.md"
        }
        self.relDoneJson = relDoneJson
    }
}

public enum ReceiptCheckResult: Sendable, Equatable {
    case missing
    case invalidJSON(String)
    case mismatch(reason: String)
    case valid(CTPDoneReceipt)
}

public final class MailboxWatcher: @unchecked Sendable {
    public let mailboxDir: URL
    public let taskId: String
    public let nonce: String
    public let debounceSec: Double
    public let fallbackPollSec: Double

    private let onEvent: @Sendable (CTPEventEntry) -> Void
    private let onReceipt: @Sendable (CTPDoneReceipt) -> Void
    private let onReceiptRejected: (@Sendable (String) -> Void)?

    private let queue: DispatchQueue
    private let stateLock = OSAllocatedUnfairLock<State>(uncheckedState: State())

    private struct State: @unchecked Sendable {
        var started = false
        var stopped = false
        var dirSource: DispatchSourceFileSystemObject?
        var pollTimer: DispatchSourceTimer?
        var debounceGeneration: UInt64 = 0
        var eventsOffset: UInt64 = 0
        var partialLineBuffer = Data()
        var receiptEmitted = false
        var lastRejectedDigest: Data?
    }

    public init(
        mailboxDir: URL,
        taskId: String,
        nonce: String,
        debounceSec: Double = 0.15,
        fallbackPollSec: Double = 0.25,
        onEvent: @escaping @Sendable (CTPEventEntry) -> Void,
        onReceipt: @escaping @Sendable (CTPDoneReceipt) -> Void,
        onReceiptRejected: (@Sendable (String) -> Void)? = nil
    ) {
        self.mailboxDir = mailboxDir
        self.taskId = taskId
        self.nonce = nonce
        self.debounceSec = max(0.01, debounceSec)
        self.fallbackPollSec = max(0.02, fallbackPollSec)
        self.onEvent = onEvent
        self.onReceipt = onReceipt
        self.onReceiptRejected = onReceiptRejected
        self.queue = DispatchQueue(label: "dev.castor.mailbox.\(taskId)", qos: .utility)
    }

    deinit {
        stop()
    }

    // MARK: - Static Mailbox Helpers

    public static func relativePath(
        projectDir: String,
        mountDir: String,
        taskId: String,
        filename: String
    ) -> String {
        let canonProject = CastorPaths.canonicalPath(projectDir)
        let canonMount = CastorPaths.canonicalPath(mountDir)
        let suffix = ".castor/tasks/\(taskId)/\(filename)"

        if canonProject == canonMount {
            return suffix
        }
        let mountPrefix = canonMount.hasSuffix("/") ? canonMount : canonMount + "/"
        if canonProject.hasPrefix(mountPrefix) {
            let relProject = String(canonProject.dropFirst(mountPrefix.count))
            if relProject.isEmpty {
                return suffix
            }
            return "\(relProject)/\(suffix)"
        }
        return suffix
    }

    public static func mailboxPaths(
        projectDir: String,
        mountDir: String,
        taskId: String
    ) -> MailboxPaths {
        let dir = CastorPaths.taskMailboxDir(projectDir: projectDir, taskId: taskId)
        return MailboxPaths(
            mailboxDir: dir,
            taskJsonURL: dir.appendingPathComponent("task.json", isDirectory: false),
            briefURL: dir.appendingPathComponent("brief.md", isDirectory: false),
            inboxURL: dir.appendingPathComponent("inbox.jsonl", isDirectory: false),
            eventsURL: dir.appendingPathComponent("events.jsonl", isDirectory: false),
            resultURL: dir.appendingPathComponent("result.md", isDirectory: false),
            doneURL: dir.appendingPathComponent("done.json", isDirectory: false),
            relTaskJson: relativePath(projectDir: projectDir, mountDir: mountDir, taskId: taskId, filename: "task.json"),
            relInboxJsonl: relativePath(projectDir: projectDir, mountDir: mountDir, taskId: taskId, filename: "inbox.jsonl"),
            relResultMd: relativePath(projectDir: projectDir, mountDir: mountDir, taskId: taskId, filename: "result.md"),
            relDoneJson: relativePath(projectDir: projectDir, mountDir: mountDir, taskId: taskId, filename: "done.json")
        )
    }

    public static func createMailbox(
        projectDir: String,
        mountDir: String,
        taskId: String,
        nonce: String,
        briefText: String,
        timeoutSec: Double,
        model: String?,
        isFollowup: Bool,
        createdAt: Date = Date()
    ) throws -> MailboxPaths {
        let canonProject = CastorPaths.canonicalPath(projectDir)
        let canonMount = CastorPaths.canonicalPath(mountDir)
        let paths = mailboxPaths(projectDir: canonProject, mountDir: canonMount, taskId: taskId)

        let fm = FileManager.default
        try fm.createDirectory(at: paths.mailboxDir, withIntermediateDirectories: true)

        let instructions = "Read brief.md in this directory and execute the task. During execution, append 2-4 brief progress lines to events.jsonl (JSONL, e.g. {\"type\":\"progress\",\"step\":\"analyze\",\"pct\":25,\"message\":\"Inspecting codebase\"} or {\"type\":\"blocked\",\"message\":\"Need input\"} if stuck). Then write a clear, human-readable Markdown report (without CTP/1 headers or internal IDs) to result.md, and atomically write done.json with exact JSON: {\"protocol\":\"ctp/1\",\"task_id\":\"\(taskId)\",\"nonce\":\"\(nonce)\",\"status\":\"ok\",\"summary\":\"1-2 sentence summary\"} (allowed status: ok, partial, blocked, needs_input)."
        let manifest = CTPTaskManifest(
            protocol: CTPWire.protocolVersion,
            taskId: taskId,
            nonce: nonce,
            projectDir: canonProject,
            mountDir: canonMount,
            createdAt: createdAt,
            timeoutSec: timeoutSec,
            model: model,
            isFollowup: isFollowup,
            briefFile: "brief.md",
            resultFile: "result.md",
            doneFile: "done.json",
            instructions: instructions
        )
        let encoder = CDPCodec.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: paths.taskJsonURL, options: .atomic)

        let briefData = Data(briefText.utf8)
        try briefData.write(to: paths.briefURL, options: .atomic)

        return paths
    }

    public static func appendInboxEntry(_ entry: CTPInboxEntry, to inboxURL: URL) throws {
        var data = try CDPCodec.encoder.encode(entry)
        data.append(0x0A)

        let fm = FileManager.default
        let parent = inboxURL.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        }

        let fd = Darwin.open(inboxURL.path, O_WRONLY | O_CREAT | O_APPEND, mode_t(0o644))
        guard fd >= 0 else {
            throw CastorError(
                code: .internalError,
                message: "Failed to open inbox.jsonl for append: \(String(cString: strerror(errno)))"
            )
        }
        defer { Darwin.close(fd) }

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw CastorError(
                        code: .internalError,
                        message: "Failed to write inbox.jsonl: \(String(cString: strerror(errno)))"
                    )
                }
                written += n
            }
        }
    }

    public static func readValidatedReceipt(
        doneURL: URL,
        expectedTaskId: String,
        expectedNonce: String
    ) -> ReceiptCheckResult {
        guard FileManager.default.fileExists(atPath: doneURL.path) else {
            return .missing
        }
        let data: Data
        do {
            data = try Data(contentsOf: doneURL)
        } catch {
            return .invalidJSON("Unable to read done.json: \(error.localizedDescription)")
        }
        guard !data.isEmpty else {
            return .invalidJSON("Empty done.json")
        }
        let receipt: CTPDoneReceipt
        do {
            receipt = try CDPCodec.decoder.decode(CTPDoneReceipt.self, from: data)
        } catch {
            return .invalidJSON("Invalid JSON in done.json: \(error.localizedDescription)")
        }
        if receipt.protocol.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != CTPWire.protocolVersion {
            return .mismatch(reason: "Protocol mismatch: expected \(CTPWire.protocolVersion), got \(receipt.protocol)")
        }
        if receipt.taskId != expectedTaskId {
            return .mismatch(reason: "Task ID mismatch: expected \(expectedTaskId), got \(receipt.taskId)")
        }
        if receipt.nonce != expectedNonce {
            return .mismatch(reason: "Nonce mismatch: expected \(expectedNonce), got \(receipt.nonce)")
        }
        return .valid(receipt)
    }

    public static func readResultMarkdown(resultURL: URL) -> String? {
        guard FileManager.default.fileExists(atPath: resultURL.path) else {
            return nil
        }
        guard let text = try? String(contentsOf: resultURL, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : text
    }

    // MARK: - Instance Monitoring

    public func readValidatedReceipt() -> ReceiptCheckResult {
        Self.readValidatedReceipt(
            doneURL: mailboxDir.appendingPathComponent("done.json", isDirectory: false),
            expectedTaskId: taskId,
            expectedNonce: nonce
        )
    }

    public func readResultMarkdown() -> String? {
        Self.readResultMarkdown(
            resultURL: mailboxDir.appendingPathComponent("result.md", isDirectory: false)
        )
    }

    public func start() {
        let shouldStart: Bool = stateLock.withLock { state in
            if state.started || state.stopped { return false }
            state.started = true
            return true
        }
        guard shouldStart else { return }

        // 1. Directory vnode monitor via DispatchSource
        let fd = Darwin.open(mailboxDir.path, O_EVTONLY)
        if fd >= 0 {
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .attrib, .rename],
                queue: queue
            )
            source.setEventHandler { [weak self] in
                self?.scheduleDebouncedScan()
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }
            let installed: Bool = stateLock.withLock { state in
                if state.stopped {
                    return false
                }
                state.dirSource = source
                return true
            }
            if installed {
                source.resume()
            } else {
                source.cancel()
            }
        }

        // 2. Lightweight fallback timer (catches in-place appends to events.jsonl / done.json)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let pollNs = max(20_000_000, Int(fallbackPollSec * 1_000_000_000))
        timer.schedule(
            deadline: .now() + .nanoseconds(pollNs),
            repeating: .nanoseconds(pollNs),
            leeway: .milliseconds(25)
        )
        timer.setEventHandler { [weak self] in
            self?.performScan()
        }
        let timerInstalled: Bool = stateLock.withLock { state in
            if state.stopped {
                return false
            }
            state.pollTimer = timer
            return true
        }
        if timerInstalled {
            timer.resume()
        } else {
            timer.cancel()
        }

        // Initial immediate scan
        queue.async { [weak self] in
            self?.performScan()
        }
    }

    public func stop() {
        let (dirSource, pollTimer): (DispatchSourceFileSystemObject?, DispatchSourceTimer?) =
            stateLock.withLock { state in
                if state.stopped {
                    return (nil, nil)
                }
                state.stopped = true
                state.debounceGeneration &+= 1
                let d = state.dirSource
                let t = state.pollTimer
                state.dirSource = nil
                state.pollTimer = nil
                return (d, t)
            }
        dirSource?.cancel()
        pollTimer?.cancel()
    }

    public func scanNow() {
        queue.async { [weak self] in
            self?.performScan()
        }
    }

    private func scheduleDebouncedScan() {
        let gen: UInt64? = stateLock.withLock { state in
            if state.stopped { return nil }
            state.debounceGeneration &+= 1
            return state.debounceGeneration
        }
        guard let gen else { return }
        let delayNs = max(10_000_000, Int(debounceSec * 1_000_000_000))
        queue.asyncAfter(deadline: .now() + .nanoseconds(delayNs)) { [weak self] in
            guard let self else { return }
            let shouldRun = self.stateLock.withLock { state in
                !state.stopped && state.debounceGeneration == gen
            }
            if shouldRun {
                self.performScan()
            }
        }
    }

    private func performScan() {
        let isStopped = stateLock.withLock { $0.stopped }
        if isStopped { return }

        scanEventsFile()
        scanDoneReceipt()
    }

    private func scanEventsFile() {
        let eventsURL = mailboxDir.appendingPathComponent("events.jsonl", isDirectory: false)
        guard FileManager.default.fileExists(atPath: eventsURL.path) else { return }

        guard let handle = try? FileHandle(forReadingFrom: eventsURL) else { return }
        defer { try? handle.close() }

        let fileSize = (try? handle.seekToEnd()) ?? 0

        let (currentOffset, existingPartial): (UInt64, Data) = stateLock.withLock { state in
            if fileSize < state.eventsOffset {
                state.eventsOffset = 0
                state.partialLineBuffer.removeAll(keepingCapacity: true)
            }
            return (state.eventsOffset, state.partialLineBuffer)
        }

        guard fileSize > currentOffset else { return }

        do {
            try handle.seek(toOffset: currentOffset)
        } catch {
            return
        }
        guard let chunk = try? handle.readToEnd(), !chunk.isEmpty else { return }

        let newOffset = currentOffset + UInt64(chunk.count)
        var buffer = existingPartial
        buffer.append(chunk)

        var completeLines: [Data] = []
        var searchStart = buffer.startIndex
        while let nlIdx = buffer[searchStart...].firstIndex(of: 0x0A) {
            let line = buffer[searchStart..<nlIdx]
            if !line.isEmpty {
                completeLines.append(Data(line))
            }
            searchStart = buffer.index(after: nlIdx)
        }
        let remainder = Data(buffer[searchStart...])

        stateLock.withLock { state in
            state.eventsOffset = newOffset
            state.partialLineBuffer = remainder
        }

        let decoder = CDPCodec.decoder
        for lineData in completeLines {
            if stateLock.withLock({ $0.stopped }) { return }
            if let entry = try? decoder.decode(CTPEventEntry.self, from: lineData) {
                onEvent(entry)
            }
        }
    }

    private func scanDoneReceipt() {
        let alreadyEmitted = stateLock.withLock { $0.receiptEmitted || $0.stopped }
        if alreadyEmitted { return }

        let doneURL = mailboxDir.appendingPathComponent("done.json", isDirectory: false)
        let result = Self.readValidatedReceipt(
            doneURL: doneURL,
            expectedTaskId: taskId,
            expectedNonce: nonce
        )

        switch result {
        case .missing, .invalidJSON:
            return
        case .mismatch(let reason):
            let rawData = (try? Data(contentsOf: doneURL)) ?? Data(reason.utf8)
            let shouldNotify: Bool = stateLock.withLock { state in
                if state.stopped || state.lastRejectedDigest == rawData {
                    return false
                }
                state.lastRejectedDigest = rawData
                return true
            }
            if shouldNotify {
                onReceiptRejected?(reason)
            }
        case .valid(let receipt):
            let shouldEmit: Bool = stateLock.withLock { state in
                if state.stopped || state.receiptEmitted {
                    return false
                }
                state.receiptEmitted = true
                return true
            }
            if shouldEmit {
                onReceipt(receipt)
            }
        }
    }
}
