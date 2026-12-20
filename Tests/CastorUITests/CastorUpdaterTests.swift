import CastorProtocol
@testable import CastorUI
import Foundation
import Testing

@Suite("CastorUpdater")
struct CastorUpdaterTests {
    @Test("UpdateSemver parses tags and compares numerically")
    func semverComparisons() {
        #expect(UpdateSemver("v0.1.1") == UpdateSemver(major: 0, minor: 1, patch: 1))
        #expect(UpdateSemver("0.1.10")! > UpdateSemver("0.1.2")!)
        #expect(UpdateSemver("v0.2.0")! > UpdateSemver("0.1.99")!)
        #expect(UpdateSemver("1.0") == UpdateSemver(major: 1, minor: 0, patch: 0))
        #expect(UpdateSemver("invalid") == nil)

        #expect(UpdateSemver.isNewer("v0.1.2", than: "0.1.1") == true)
        #expect(UpdateSemver.isNewer("0.1.1", than: "0.1.1") == false)
        #expect(UpdateSemver.isNewer("0.1.0", than: "0.1.1") == false)
    }

    @Test("parseGitHubReleaseJSON extracts DMG URL, size, digest SHA-256, and sha256 asset URL")
    func githubReleaseJSONParsing() throws {
        let sha = String(repeating: "a", count: 64)
        let json = """
        {
          "tag_name": "v0.1.2",
          "html_url": "https://github.com/Cluas/castor/releases/tag/v0.1.2",
          "body": "Bug fixes and speedups.",
          "assets": [
            {
              "name": "Castor-0.1.2-arm64.dmg",
              "browser_download_url": "https://github.com/Cluas/castor/releases/download/v0.1.2/Castor-0.1.2-arm64.dmg",
              "size": 4563197,
              "digest": "sha256:\(sha)"
            },
            {
              "name": "Castor-0.1.2-arm64.dmg.sha256",
              "browser_download_url": "https://github.com/Cluas/castor/releases/download/v0.1.2/Castor-0.1.2-arm64.dmg.sha256",
              "size": 89
            }
          ]
        }
        """
        let info = try CastorUpdater.parseGitHubReleaseJSON(Data(json.utf8), arch: "arm64")
        #expect(info.version == "0.1.2")
        #expect(info.tagName == "v0.1.2")
        #expect(info.htmlURL.absoluteString == "https://github.com/Cluas/castor/releases/tag/v0.1.2")
        #expect(info.notes == "Bug fixes and speedups.")
        #expect(info.dmgURL?.absoluteString == "https://github.com/Cluas/castor/releases/download/v0.1.2/Castor-0.1.2-arm64.dmg")
        #expect(info.dmgSize == 4563197)
        #expect(info.sha256 == sha)
        #expect(info.sha256URL?.absoluteString == "https://github.com/Cluas/castor/releases/download/v0.1.2/Castor-0.1.2-arm64.dmg.sha256")
    }

    @Test("parseTagFromRedirectURL handles GitHub HTML redirect fallback")
    func redirectFallbackParsing() {
        let u1 = URL(string: "https://github.com/Cluas/castor/releases/tag/v0.1.2")!
        let u2 = URL(string: "https://github.com/Cluas/castor/releases")!
        #expect(CastorUpdater.parseTagFromRedirectURL(u1) == "v0.1.2")
        #expect(CastorUpdater.parseTagFromRedirectURL(u2) == nil)
    }

    @Test("parseSHA256Text extracts valid 64-hex hashes and rejects malformed lines")
    func sha256TextParsing() {
        let validHex = "4A6E94E5CFE1392791B031842D0CF9B60B5F9785A74EBEC91B7BA6808C7A5F8A"
        let line = "\(validHex)  Castor-0.1.0-arm64.dmg\n"
        #expect(CastorUpdater.parseSHA256Text(line) == validHex.lowercased())
        #expect(CastorUpdater.parseSHA256Text("not-a-hash  file.dmg") == nil)
    }

    @Test("detectInstallability distinguishes writable app bundle, read-only volume, non-writable folder, and CLI binary")
    func installabilityDetection() {
        let apps = URL(fileURLWithPath: "/Applications/Castor.app", isDirectory: true)
        let dmgMounted = URL(fileURLWithPath: "/Volumes/Castor 0.1.1/Castor.app", isDirectory: true)
        let cliBin = URL(fileURLWithPath: "/usr/local/bin/castor", isDirectory: false)

        #expect(CastorUpdater.detectInstallability(bundleURL: apps, isWritable: true) == .inPlaceAppBundle(apps))
        #expect(CastorUpdater.detectInstallability(bundleURL: apps, isWritable: false) == .nonWritableFolder(apps))
        #expect(CastorUpdater.detectInstallability(bundleURL: dmgMounted, isWritable: false) == .readOnlyVolume(dmgMounted))
        #expect(CastorUpdater.detectInstallability(bundleURL: cliBin, isWritable: true) == .nonAppBinary)
        #expect(CastorUpdater.detectInstallability(bundleURL: apps, isWritable: true).canInstallInPlace == true)
        #expect(CastorUpdater.detectInstallability(bundleURL: dmgMounted, isWritable: false).canInstallInPlace == false)
    }

    @Test("shouldResetAccessibilityTCC preserves TCC when Designated Requirement matches across builds")
    func tccResetPolicy() {
        let devIDv1 = CastorUpdater.CodeSignSummary(
            isAdHoc: false,
            cdHash: "aaaa1111",
            designatedRequirement: "anchor apple generic and identifier \"dev.castor.app\""
        )
        let devIDv2 = CastorUpdater.CodeSignSummary(
            isAdHoc: false,
            cdHash: "bbbb2222",
            designatedRequirement: "anchor apple generic and identifier \"dev.castor.app\""
        )
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: devIDv1, new: devIDv2) == false)

        let selfSignedV1 = CastorUpdater.CodeSignSummary(
            isAdHoc: false,
            cdHash: "cccc3333",
            designatedRequirement: "identifier \"dev.castor.app\" and certificate leaf = H\"deadbeef\""
        )
        let selfSignedV2 = CastorUpdater.CodeSignSummary(
            isAdHoc: false,
            cdHash: "dddd4444",
            designatedRequirement: "identifier \"dev.castor.app\" and certificate leaf = H\"deadbeef\""
        )
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: selfSignedV1, new: selfSignedV2) == false)

        let adHocV1 = CastorUpdater.CodeSignSummary(
            isAdHoc: true,
            cdHash: "1111",
            designatedRequirement: "cdhash H\"1111\""
        )
        let adHocV2 = CastorUpdater.CodeSignSummary(
            isAdHoc: true,
            cdHash: "2222",
            designatedRequirement: "cdhash H\"2222\""
        )
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: adHocV1, new: adHocV2) == true)
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: adHocV1, new: devIDv1) == true)

        let noDRAdHocOld = CastorUpdater.CodeSignSummary(isAdHoc: true, cdHash: "1111", designatedRequirement: nil)
        let noDRAdHocNew = CastorUpdater.CodeSignSummary(isAdHoc: true, cdHash: "2222", designatedRequirement: nil)
        let noDRCertNew = CastorUpdater.CodeSignSummary(isAdHoc: false, cdHash: "2222", designatedRequirement: nil)
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: noDRAdHocOld, new: noDRAdHocNew) == true)
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: noDRCertNew, new: noDRCertNew) == false)
        #expect(CastorUpdater.shouldResetAccessibilityTCC(old: noDRAdHocOld, new: noDRCertNew) == false)
    }
}
