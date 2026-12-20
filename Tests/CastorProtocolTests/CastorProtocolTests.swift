import Foundation
import Testing
@testable import CastorProtocol

@Suite("CastorProtocol")
struct CastorProtocolTests {
    @Test("TaskPhase transitions and terminal flags")
    func taskPhaseTransitionsAndTerminalFlags() {
        #expect(!TaskPhase.queued.isTerminal)
        #expect(!TaskPhase.running.isTerminal)
        #expect(TaskPhase.done.isTerminal)
        #expect(TaskPhase.blocked.isTerminal)
        #expect(TaskPhase.timeout.isTerminal)

        #expect(TaskPhase.queued.canTransition(to: .leasing))
        #expect(TaskPhase.leasing.canTransition(to: .dispatching))
        #expect(TaskPhase.running.canTransition(to: .blocked))
        #expect(TaskPhase.running.canTransition(to: .needsAttention))
        #expect(TaskPhase.needsAttention.canTransition(to: .running))
        #expect(!TaskPhase.done.canTransition(to: .running))
        #expect(!TaskPhase.queued.canTransition(to: .done))
    }

    @Test("CTP/1 round trip and wire headers")
    func ctpRoundTripAndWireHeaders() throws {
        let manifest = CTPTaskManifest(
            taskId: "20261218-001",
            nonce: "ab12cd34",
            projectDir: "/tmp/proj",
            mountDir: "/tmp",
            timeoutSec: 900,
            model: "Neon",
            isFollowup: false
        )
        let data = try CDPCodec.encoder.encode(manifest)
        let decoded = try CDPCodec.decoder.decode(CTPTaskManifest.self, from: data)
        #expect(decoded.taskId == "20261218-001")
        #expect(decoded.nonce == "ab12cd34")
        #expect(decoded.protocol == "ctp/1")

        let receipt = CTPDoneReceipt(
            taskId: "20261218-001",
            nonce: "ab12cd34",
            status: .blocked,
            summary: "Need host npm install",
            changedFiles: ["package.json"],
            checks: [CTPCheckResult(cmd: "npm test", exitCode: 1, summary: "missing dep")],
            blocked: CTPBlocker(kind: "host_command", message: "Sandbox cannot run npm install", suggestedCommand: "npm install")
        )
        let rData = try CDPCodec.encoder.encode(receipt)
        let rDecoded = try CDPCodec.decoder.decode(CTPDoneReceipt.self, from: rData)
        #expect(rDecoded == receipt)

        #expect(
            CTPWire.dispatchPrompt(relTaskJson: ".castor/tasks/20261218-001/task.json", nonce: "ab12cd34") ==
            "CTP/1 task=.castor/tasks/20261218-001/task.json nonce=ab12cd34"
        )
        #expect(
            CTPWire.dispatchPrompt(relTaskJson: "app/.castor/tasks/t2/task.json", nonce: "ff00", isFollowup: true) ==
            "CTP/1 followup=app/.castor/tasks/t2/task.json nonce=ff00"
        )
    }

    @Test("Tolerant CTPDoneReceipt decoding accepts status synonyms, extra keys, and summary fallbacks")
    func tolerantDoneReceiptDecodingAndSelfContainedManifest() throws {
        // 1. Exact reproduction from real Gemini output: status="done", extra fields, no result.md
        let doneStatusJSON = """
        {
          "protocol": "ctp/1",
          "task_id": "20261219-043744-322f3ea8",
          "nonce": "869b4b724e924c26",
          "status": "done",
          "verdict": "Go",
          "report_path": "/tmp/review.md",
          "summary": "Review approved",
          "completed_at": "2026-12-19T04:43:10Z"
        }
        """
        let decoded1 = try CDPCodec.decoder.decode(CTPDoneReceipt.self, from: Data(doneStatusJSON.utf8))
        #expect(decoded1.status == .ok)
        #expect(decoded1.summary == "Review approved")
        #expect(decoded1.protocol == "ctp/1")

        // 2. Synonyms, omitted protocol, message fallback, and non-conforming checks/blocked shapes
        for (rawStatus, expected) in [
            ("completed", CTPDoneStatus.ok),
            ("success", .ok),
            ("OK", .ok),
            ("incomplete", .partial),
            ("needs_attention", .needsInput),
        ] {
            let json = """
            {
              "task_id": "t-1",
              "nonce": "n-1",
              "status": "\(rawStatus)",
              "message": "Finished via message fallback",
              "checks": ["swift test ok"],
              "blocked": false
            }
            """
            let receipt = try CDPCodec.decoder.decode(CTPDoneReceipt.self, from: Data(json.utf8))
            #expect(receipt.status == expected)
            #expect(receipt.protocol == "ctp/1")
            #expect(receipt.summary == "Finished via message fallback")
            #expect(receipt.checks == nil)
            #expect(receipt.blocked == nil)
        }

        // 3. Unknown status still fails cleanly
        let badStatusJSON = """
        {"protocol":"ctp/1","task_id":"t-1","nonce":"n-1","status":"banana","summary":"x"}
        """
        #expect(throws: Error.self) {
            _ = try CDPCodec.decoder.decode(CTPDoneReceipt.self, from: Data(badStatusJSON.utf8))
        }

        // 4. Self-contained manifest and nudge prompt
        let manifest = CTPTaskManifest(
            taskId: "t-9",
            nonce: "nn9",
            projectDir: "/tmp/p",
            mountDir: "/tmp/p",
            timeoutSec: 300,
            briefFile: "brief.md",
            resultFile: "result.md",
            doneFile: "done.json",
            instructions: "Write result.md then done.json"
        )
        let mDecoded = try CDPCodec.decoder.decode(CTPTaskManifest.self, from: try CDPCodec.encoder.encode(manifest))
        #expect(mDecoded.resultFile == "result.md")
        #expect(mDecoded.doneFile == "done.json")
        #expect(mDecoded.instructions == "Write result.md then done.json")

        let nudge = CTPWire.nudgeReceiptPrompt(
            relDoneJson: ".castor/tasks/t-9/done.json",
            relResultMd: ".castor/tasks/t-9/result.md",
            taskId: "t-9",
            nonce: "nn9",
            rejectionReason: "Nonce mismatch"
        )
        #expect(nudge.hasPrefix("CTP/1 nudge=.castor/tasks/t-9/done.json task_id=t-9 nonce=nn9"))
        #expect(nudge.contains("Previous done.json was rejected (Nonce mismatch)."))
        #expect(nudge.contains(".castor/tasks/t-9/result.md"))
        #expect(nudge.contains("\"protocol\":\"ctp/1\""))
    }

    @Test("CDP/1 frame round trip")
    func cdpFrameRoundTrip() throws {
        let req = CDPRequest(id: "req-1", method: "task.submit", params: try JSONValue.encodeToValue(TaskSubmitParams(dir: "/tmp/p", briefText: "hi")))
        let line = try CDPFrame.request(req).encodeLine()
        let decoded = try CDPFrame.decode(line: line)
        #expect(decoded == .request(req))

        let err = CastorError(code: .tccDenied, message: "Missing TCC", retryable: false, remediation: "Grant Accessibility")
        let resp = CDPResponse(id: "req-1", error: err)
        let respLine = try CDPFrame.response(resp).encodeLine()
        #expect(try CDPFrame.decode(line: respLine) == .response(resp))

        let ev = CDPEvent(event: "task.state", taskId: "t1", payload: .object(["phase": .string("running")]))
        let evLine = try CDPFrame.event(ev).encodeLine()
        #expect(try CDPFrame.decode(line: evLine) == .event(ev))
    }

    @Test("Paths canonicalization and CASTOR_HOME override")
    func pathsCanonicalizationAndEnvOverride() {
        let env = ["CASTOR_HOME": "/tmp/custom-castor-home"]
        #expect(CastorPaths.homeDir(environment: env).path.hasSuffix("/custom-castor-home"))
        #expect(CastorPaths.socketPath(environment: env).path.hasSuffix("/custom-castor-home/daemon.sock"))
        #expect(CastorPaths.dbPath(environment: env).path.hasSuffix("/custom-castor-home/state.db"))
        #expect(CastorPaths.lanConfigPath(environment: env).path.hasSuffix("/custom-castor-home/lan.json"))
    }

    @Test("LANConfigStore token generation, constant-time compare, permissions, and path policy")
    func lanConfigStoreAndPathSecurity() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("castor-lan-proto-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let token1 = LANConfigStore.generateToken()
        let token2 = LANConfigStore.generateToken()
        #expect(token1.hasPrefix("cst_"))
        #expect(token1.count == 68)
        #expect(token1 != token2)
        #expect(LANConfigStore.constantTimeEqual(token1, token1))
        #expect(!LANConfigStore.constantTimeEqual(token1, token2))
        #expect(!LANConfigStore.constantTimeEqual(token1, token1 + "x"))

        let allowedDir = tempRoot.appendingPathComponent("allowed", isDirectory: true)
        let nestedDir = allowedDir.appendingPathComponent("sub/project", isDirectory: true)
        let siblingDir = tempRoot.appendingPathComponent("allowed2", isDirectory: true)
        let secretDir = tempRoot.appendingPathComponent("secret", isDirectory: true)
        try fm.createDirectory(at: nestedDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: siblingDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: secretDir, withIntermediateDirectories: true)

        let symlinkEscape = allowedDir.appendingPathComponent("escape", isDirectory: false)
        try fm.createSymbolicLink(at: symlinkEscape, withDestinationURL: secretDir)

        let allowed = [allowedDir.path]
        #expect(LANConfigStore.isPathAllowed(allowedDir.path, allowedFolders: allowed))
        #expect(LANConfigStore.isPathAllowed(nestedDir.path, allowedFolders: allowed))
        #expect(!LANConfigStore.isPathAllowed(siblingDir.path, allowedFolders: allowed))
        #expect(!LANConfigStore.isPathAllowed(allowedDir.path + "/../secret", allowedFolders: allowed))
        #expect(!LANConfigStore.isPathAllowed(symlinkEscape.path, allowedFolders: allowed))
        #expect(!LANConfigStore.isPathAllowed(nestedDir.path, allowedFolders: []))

        let configURL = tempRoot.appendingPathComponent("nested-home/lan.json", isDirectory: false)
        let cfg = LANConfig(
            enabled: true,
            port: 18421,
            bindMode: .loopbackOnly,
            token: token1,
            allowedFolders: [allowedDir.path],
            defaultWorkspaceDir: allowedDir.path,
            advertiseBonjour: false
        )
        try LANConfigStore.save(cfg, to: configURL)
        let loaded = LANConfigStore.load(from: configURL)
        #expect(loaded == cfg)

        let attrs = try fm.attributesOfItem(atPath: configURL.path)
        let posix = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(posix == 0o600)
    }

    @Test("Tolerant CTPEventEntry decoding supports omitted timestamps, synonyms, float pct, and string blockers")
    func tolerantEventEntryDecoding() throws {
        // 1. Minimal progress without ts, using step/stage/progress synonyms and float pct
        let json1 = """
        {"type":"step","stage":"build","progress":42.6,"summary":"Compiling Swift modules"}
        """
        let e1 = try CDPCodec.decoder.decode(CTPEventEntry.self, from: Data(json1.utf8))
        #expect(e1.type == .progress)
        #expect(e1.step == "build")
        #expect(e1.pct == 43)
        #expect(e1.message == "Compiling Swift modules")

        // 2. Blocked alias with plain string blocker and omitted message -> falls back safely
        let json2 = """
        {"type":"needs_attention","blocked":"Confirm database migration","text":"Confirm database migration"}
        """
        let e2 = try CDPCodec.decoder.decode(CTPEventEntry.self, from: Data(json2.utf8))
        #expect(e2.type == .blocked)
        #expect(e2.blocked?.message == "Confirm database migration")
        #expect(e2.message == "Confirm database migration")

        // 3. Milestone alias + epoch timestamp + clamped pct
        let json3 = """
        {"ts":1766200000.0,"type":"checkpoint","pct":140,"message":"Suite passed"}
        """
        let e3 = try CDPCodec.decoder.decode(CTPEventEntry.self, from: Data(json3.utf8))
        #expect(e3.type == .milestone)
        #expect(e3.pct == 100)
        #expect(e3.message == "Suite passed")
    }
}
