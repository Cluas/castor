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
    }
}
