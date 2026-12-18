import Foundation
import Testing

@Suite("CastorAX Static Safety Invariants")
struct SafetyInvariantsTests {
    private static func castorAXSourceFiles() throws -> [URL] {
        let testFile = URL(fileURLWithPath: #filePath)
        let repoRoot = testFile
            .deletingLastPathComponent() // CastorAXTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let axDir = repoRoot.appendingPathComponent("Sources/CastorAX", isDirectory: true)
        let entries = try FileManager.default.contentsOfDirectory(
            at: axDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        return entries
            .filter { $0.pathExtension == "swift" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test("Zero forbidden foreground/mouse/raise/force-cast tokens across Sources/CastorAX")
    func zeroForbiddenTokens() throws {
        let files = try Self.castorAXSourceFiles()
        #expect(!files.isEmpty)

        let forbiddenLiterals = [
            "AXRaise",
            "kAXRaiseAction",
            "unhide",
            "NSApp.activate",
            "CGWarpMouseCursorPosition",
            "mouseEventSource",
            "as!",
            "/bin/ps",
            "/usr/bin/ps",
        ]

        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            for token in forbiddenLiterals {
                #expect(
                    !source.contains(token),
                    "Forbidden token '\(token)' found in \(file.lastPathComponent)"
                )
            }
        }
    }

    @Test("activate* only appears inside isolated restorePreviousNonGeminiApp with Gemini guard")
    func activateOnlyInIsolatedRestoreFunction() throws {
        let files = try Self.castorAXSourceFiles()
        #expect(!files.isEmpty)

        let regex = try NSRegularExpression(pattern: #"\bactivate\w*"#, options: [.caseInsensitive])
        let fnHeader = "public func restorePreviousNonGeminiApp(_ prevApp: NSRunningApplication, geminiPID: pid_t) -> Bool {"

        var foundIsolatedFunction = false

        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            var isolatedRange: Range<String.Index>? = nil

            if let headerRange = source.range(of: fnHeader) {
                foundIsolatedFunction = true
                // Locate matching closing brace of restorePreviousNonGeminiApp.
                var depth = 0
                var idx = headerRange.lowerBound
                var endIndex = source.endIndex
                while idx < source.endIndex {
                    let ch = source[idx]
                    if ch == "{" {
                        depth += 1
                    } else if ch == "}" {
                        depth -= 1
                        if depth == 0 {
                            endIndex = source.index(after: idx)
                            break
                        }
                    }
                    idx = source.index(after: idx)
                }
                let fnRange = headerRange.lowerBound..<endIndex
                isolatedRange = fnRange

                let fnBody = String(source[fnRange])
                #expect(
                    fnBody.contains("prevApp.bundleIdentifier != GeminiConstants.bundleID && prevApp.processIdentifier != geminiPID"),
                    "restorePreviousNonGeminiApp must explicitly verify bundleIdentifier and processIdentifier against Gemini"
                )
            }

            let nsRange = NSRange(source.startIndex..., in: source)
            let matches = regex.matches(in: source, range: nsRange)
            for match in matches {
                guard let matchRange = Range(match.range, in: source) else { continue }
                let allowed: Bool
                if let iso = isolatedRange {
                    allowed = matchRange.lowerBound >= iso.lowerBound && matchRange.upperBound <= iso.upperBound
                } else {
                    allowed = false
                }
                let matchedText = String(source[matchRange])
                #expect(
                    allowed,
                    "Disallowed '\\bactivate\\w*' match '\(matchedText)' in \(file.lastPathComponent) outside restorePreviousNonGeminiApp"
                )
            }
        }

        #expect(foundIsolatedFunction, "restorePreviousNonGeminiApp must exist in Sources/CastorAX")
    }

    @Test("Every /usr/bin/open invocation passes -g flag")
    func everyOpenCallPassesBackgroundFlag() throws {
        let files = try Self.castorAXSourceFiles()
        let openCallRegex = try NSRegularExpression(pattern: #""/usr/bin/open"\s*,\s*\[([^\]]+)\]"#, options: [])

        var totalOpenCalls = 0
        for file in files {
            let source = try String(contentsOf: file, encoding: .utf8)
            // Verify every occurrence of "/usr/bin/open" matches the structured argument list with "-g".
            var searchStart = source.startIndex
            while let hit = source.range(of: "/usr/bin/open", range: searchStart..<source.endIndex) {
                totalOpenCalls += 1
                let lineStart = source[..<hit.lowerBound].lastIndex(of: "\n") ?? source.startIndex
                let lineEnd = source[hit.upperBound...].firstIndex(of: "\n") ?? source.endIndex
                let line = String(source[lineStart..<lineEnd])
                let nsLine = NSRange(line.startIndex..., in: line)
                let match = openCallRegex.firstMatch(in: line, range: nsLine)
                #expect(match != nil, "Unexpected /usr/bin/open call shape in \(file.lastPathComponent): \(line)")
                if let match, let argsRange = Range(match.range(at: 1), in: line) {
                    let argsList = String(line[argsRange])
                    #expect(argsList.contains("\"-g\""), "/usr/bin/open call missing \"-g\" in \(file.lastPathComponent): \(line)")
                }
                searchStart = hit.upperBound
            }
        }

        #expect(totalOpenCalls >= 2, "Expected /usr/bin/open background calls to be verified")
    }
}
