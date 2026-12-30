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

    @Test("FolderApprovalsStore blocks sensitive paths, enforces 0600, matches subdirs, and resolves choices")
    func folderApprovalsStoreAndConfirmationHelpers() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-approvals-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let fakeHome = root.appendingPathComponent("home", isDirectory: true)
        let workDir = fakeHome.appendingPathComponent("code/castor", isDirectory: true)
        let siblingDir = fakeHome.appendingPathComponent("code/castor2", isDirectory: true)
        let nestedDir = workDir.appendingPathComponent("Sources", isDirectory: true)
        let sshDir = fakeHome.appendingPathComponent(".ssh", isDirectory: true)
        let sshKeys = sshDir.appendingPathComponent("keys", isDirectory: true)
        let libDir = fakeHome.appendingPathComponent("Library", isDirectory: true)
        let keychainDir = libDir.appendingPathComponent("Keychains", isDirectory: true)
        for dir in [workDir, siblingDir, nestedDir, sshKeys, keychainDir] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // Sensitive/forbidden checks against fakeHome
        #expect(FolderApprovalsStore.isSensitiveOrForbidden("/", homeDir: fakeHome.path))
        #expect(FolderApprovalsStore.isSensitiveOrForbidden(fakeHome.path, homeDir: fakeHome.path))
        #expect(FolderApprovalsStore.isSensitiveOrForbidden("~", homeDir: FileManager.default.homeDirectoryForCurrentUser.path))
        for rel in FolderApprovalsStore.neverAutoAllowRelPaths {
            let p = fakeHome.appendingPathComponent(rel).path
            #expect(FolderApprovalsStore.isSensitiveOrForbidden(p, homeDir: fakeHome.path), "Expected \(rel) to be forbidden")
        }
        #expect(FolderApprovalsStore.isSensitiveOrForbidden(sshKeys.path, homeDir: fakeHome.path))
        #expect(FolderApprovalsStore.isSensitiveOrForbidden(libDir.path, homeDir: fakeHome.path))
        #expect(FolderApprovalsStore.isSensitiveOrForbidden(fakeHome.appendingPathComponent(".config").path, homeDir: fakeHome.path))
        #expect(!FolderApprovalsStore.isSensitiveOrForbidden(workDir.path, homeDir: fakeHome.path))

        // Persistence & POSIX permissions (0700 dir, 0600 file)
        let approvalsDir = root.appendingPathComponent("state", isDirectory: true)
        let approvalsFile = approvalsDir.appendingPathComponent("approvals.json", isDirectory: false)
        let store = FolderApprovalsStore(fileURL: approvalsFile)

        let badHome = store.add(path: NSHomeDirectory(), source: "test")
        #expect(!badHome.ok)
        let badRoot = store.add(path: "/", source: "test")
        #expect(!badRoot.ok)
        let badSSH = store.add(path: "~/.ssh", source: "test")
        #expect(!badSSH.ok)

        let added = store.add(path: workDir.path, source: "console")
        #expect(added.ok)
        #expect(added.folders.count == 1)
        let reloaded = store.load()
        #expect(reloaded.count == 1)
        #expect(reloaded.first?.source == "console")

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: approvalsDir.path)
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: approvalsFile.path)
        #expect((dirAttrs[.posixPermissions] as? Int) == 0o700)
        #expect((fileAttrs[.posixPermissions] as? Int) == 0o600)

        // Subdirectory & sibling prefix matching
        #expect(FolderApprovalsStore.isApproved(workDir.path, rules: reloaded, homeDir: fakeHome.path))
        #expect(FolderApprovalsStore.isApproved(nestedDir.path, rules: reloaded, homeDir: fakeHome.path))
        #expect(!FolderApprovalsStore.isApproved(siblingDir.path, rules: reloaded, homeDir: fakeHome.path))
        let pollutedRules = [FolderApprovalRule(path: sshDir.path, addedAt: Date(), source: "manual")]
        #expect(!FolderApprovalsStore.isApproved(sshKeys.path, rules: pollutedRules, homeDir: fakeHome.path))

        let revoked = store.revoke(path: workDir.path)
        #expect(revoked.revoked)
        #expect(store.load().isEmpty)

        // Pure confirmation helpers
        let resolved = FolderApprovalsStore.resolveFolderNames(
            ["castor", "repo"],
            connectedFolders: [workDir.path, "/tmp/a/repo", "/tmp/b/repo"]
        )
        #expect(resolved["castor"] == CastorPaths.canonicalPath(workDir.path))
        #expect(resolved["repo"] == "")

        let zhButtons = FolderApprovalsStore.confirmationButtons(from: ["拒绝", "允许", "了解更多"])
        #expect(zhButtons.allow == "允许")
        #expect(zhButtons.deny == "拒绝")

        let folderCard = ConfirmationCard(
            kind: "folder_access",
            title: "Allow access to castor?",
            body: "Gemini needs folder access",
            names: ["castor"],
            buttons: ["Cancel", "Allow", "Details"]
        )
        let opts = FolderApprovalsStore.confirmationOptions(for: folderCard)
        #expect(opts == ["allow", "always", "deny", "Details"])

        let genericCard = ConfirmationCard(
            kind: "generic",
            title: "Run command?",
            body: "",
            names: [],
            buttons: ["Allow", "Cancel"]
        )
        #expect(FolderApprovalsStore.confirmationOptions(for: genericCard) == ["allow", "deny"])

        let pending = PendingConfirmation(
            id: "q1",
            kind: folderCard.kind,
            title: folderCard.title,
            body: folderCard.body,
            names: folderCard.names,
            paths: ["castor": workDir.path],
            buttons: folderCard.buttons,
            options: opts,
            askedAt: Date()
        )
        #expect(FolderApprovalsStore.resolveChoiceButton(pending: pending, choice: "allow") == "Allow")
        #expect(FolderApprovalsStore.resolveChoiceButton(pending: pending, choice: "always") == "Allow")
        #expect(FolderApprovalsStore.resolveChoiceButton(pending: pending, choice: "deny") == "Cancel")
        #expect(FolderApprovalsStore.resolveChoiceButton(pending: pending, choice: "Details") == "Details")
        #expect(FolderApprovalsStore.resolveChoiceButton(pending: pending, choice: "bogus") == nil)
    }

    @Test("TaskDetailResult decodes backwards-compatibly without confirmation keys")
    func taskDetailBackwardsCompatibleDecode() throws {
        let task = TaskRecord(
            taskId: "t-compat",
            nonce: "n1",
            accountAlias: "user1",
            projectDir: "/tmp/p",
            mountDir: "/tmp/p",
            phase: .running,
            briefText: "hi",
            resultPath: "/tmp/p/r.md",
            mailboxDir: "/tmp/p"
        )
        let encodedTask = try CDPCodec.encoder.encode(task)
        let taskString = try #require(String(data: encodedTask, encoding: .utf8))
        let legacyJSON = "{\"task\":\(taskString),\"events\":[]}"
        let decoded = try CDPCodec.decoder.decode(TaskDetailResult.self, from: Data(legacyJSON.utf8))
        #expect(decoded.task.taskId == "t-compat")
        #expect(decoded.pendingConfirmation == nil)
        #expect(decoded.confirmations.isEmpty)
    }

    @Test("AccountsConfigStore persists 0600 config, matches longest-prefix routes, resolves nicknames, and hashes menu labels")
    func accountsConfigStoreOperations() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("castor-accounts-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let fileURL = dir.appendingPathComponent("accounts.json", isDirectory: false)
        let store = AccountsConfigStore(fileURL: fileURL)

        var cfg = try store.setNickname(alias: "user1", nickname: "Personal Ultra")
        cfg = try store.setNickname(alias: "user2", nickname: "Work")
        cfg = try store.setPolicy(autoRoute: true, adaptiveFailover: false, minCooldownSec: 8.0)
        _ = try store.addRoute(pattern: "/Users/example/work/*", accountAlias: "user2")
        let subRes = try store.addRoute(pattern: "/Users/example/work/special/*", accountAlias: "user1")
        cfg = subRes.config

        #expect(cfg.nicknames["user1"] == "Personal Ultra")
        #expect(cfg.autoRouteSwitchEnabled == true)
        #expect(cfg.adaptiveFailoverEnabled == false)
        #expect(cfg.minSwitchCooldownSec == 8.0)
        #expect(cfg.routes.count == 2)

        // Longest prefix match wins
        let deepMatch = AccountsConfigStore.matchRoute(
            forDir: "/Users/example/work/special/repo",
            routes: cfg.routes
        )
        #expect(deepMatch?.accountAlias == "user1")
        let parentMatch = AccountsConfigStore.matchRoute(
            forDir: "/Users/example/work/other",
            routes: cfg.routes
        )
        #expect(parentMatch?.accountAlias == "user2")

        // Alias resolution supports exact alias, nickname, and "Account N" fallback
        let known = ["user1", "user2", "user3"]
        #expect(AccountsConfigStore.resolveAlias(query: "Personal Ultra", knownAliases: known, nicknames: cfg.nicknames) == "user1")
        #expect(AccountsConfigStore.resolveAlias(query: "USER2", knownAliases: known, nicknames: cfg.nicknames) == "user2")
        #expect(AccountsConfigStore.resolveAlias(query: "Account 3", knownAliases: known, nicknames: cfg.nicknames) == "user3")

        // Fingerprint hashing is deterministic and never preserves raw email
        let fp1 = AccountsConfigStore.fingerprint(forMenuLabel: " Alice@Example.COM ")
        let fp2 = AccountsConfigStore.fingerprint(forMenuLabel: "alice@example.com")
        #expect(fp1 == fp2)
        #expect(fp1.count == 16)
        #expect(!fp1.contains("alice"))

        // Detected email display priority (custom nickname > detected email > Account N) & email alias lookup
        cfg = try store.upsertMenuMapping(alias: "user1", labelFingerprint: fp1, menuIndex: 0, displayLabel: "alice@example.com")
        cfg = try store.upsertMenuMapping(alias: "user3", labelFingerprint: AccountsConfigStore.fingerprint(forMenuLabel: "bob@example.com"), menuIndex: 2, displayLabel: "bob@example.com")
        let detected = AccountsConfigStore.detectedLabels(from: cfg.menuMappings)
        #expect(AccountsConfigStore.displayName(forAlias: "user1", nicknames: cfg.nicknames, detectedLabels: detected) == "Personal Ultra")
        #expect(AccountsConfigStore.displayName(forAlias: "user3", nicknames: cfg.nicknames, detectedLabels: detected) == "bob@example.com")
        #expect(AccountsConfigStore.resolveAlias(query: "BOB@EXAMPLE.COM", knownAliases: known, nicknames: cfg.nicknames, detectedLabels: detected) == "user3")
        #expect(AccountsConfigStore.resolveAlias(query: "bob", knownAliases: known, nicknames: cfg.nicknames, detectedLabels: detected) == "user3")

        // Check POSIX 0600 file permissions
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perm = (attrs[.posixPermissions] as? Int) ?? 0
        #expect(perm == 0o600)

        let removed = try store.removeRoute(id: subRes.rule.id)
        #expect(removed.removed == true)
        #expect(removed.config.routes.count == 1)
    }
}
