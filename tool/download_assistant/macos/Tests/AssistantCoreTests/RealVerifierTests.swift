import Foundation
import XCTest
@testable import AssistantCore

/// מקצה לקצה עם המאמת האמיתי (tool/verify/otzaria_verify.dart, מקומפל) ועם ה-fixtures החתומים של המאגר
/// (test/update/signature/fixtures/release: מפתח בדיקה חד-פעמי, חתימות תקינות ושגויות).
///
/// OTZARIA_VERIFY_BIN — נתיב מוחלט למאמת המקומפל של הארכיטקטורה הזאת (אותו משתנה שהמסייע קורא).
/// OTZARIA_VERIFY_FIXTURES — תיקיית ה-fixtures (ברירת המחדל: זו שבמאגר, יחסית לקובץ הזה).
/// בלי המאמת הבדיקות מדולגות עם הסבר; OTZARIA_REQUIRE_E2E=1 (ב-CI) הופך דילוג לכישלון.
final class RealVerifierTests: XCTestCase {
    private var work: URL!
    private var fixtures: URL!
    private var verifier: BundledVerifier!
    private let tag = "1.0.0+5"

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        let required = environment["OTZARIA_REQUIRE_E2E"] == "1"
        func unavailable(_ why: String) throws {
            if required { XCTFail(why) }
            throw XCTSkip(why)
        }
        guard let path = environment[VerifierLocator.environmentOverride], !path.isEmpty,
              let executable = VerifierLocator.locate(resourcesURL: nil, environment: environment)
        else {
            try unavailable("set OTZARIA_VERIFY_BIN to an absolute path of the compiled otzaria_verify to run the end-to-end tests")
            return
        }
        _ = path
        let defaultFixtures = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // AssistantCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // macos
            .deletingLastPathComponent() // download_assistant
            .deletingLastPathComponent() // tool
            .deletingLastPathComponent() // repository root
            .appendingPathComponent("test/update/signature/fixtures/release", isDirectory: true)
        fixtures = environment["OTZARIA_VERIFY_FIXTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFixtures
        guard FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("SHA256SUMS").path) else {
            try unavailable("the signed fixtures were not found in \(fixtures.path)")
            return
        }
        verifier = BundledVerifier(executable: executable)
        work = FileManager.default.temporaryDirectory
            .appendingPathComponent("otzaria-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let work = work { try? FileManager.default.removeItem(at: work) }
    }

    // MARK: - עזרים

    private func fixture(_ name: String) -> URL { fixtures.appendingPathComponent(name) }

    private func fingerprint(_ name: String = "key.fingerprint") throws -> String {
        try String(contentsOf: fixture(name), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// תיקייה פרטית עם הקבצים כפי שהמסייע מניח אותם; `overrides` מחליף קובץ בקובץ אחר מה-fixtures.
    private func makeBundle(
        tag: String? = nil, pins: [String]? = nil, overrides: [String: String] = [:]
    ) throws -> SignedReleaseBundle {
        let directory = try makePrivateDirectory(under: work)
        let bundle = SignedReleaseBundle(
            tag: tag ?? self.tag, directory: directory, fingerprints: try pins ?? [fingerprint()],
            legacyManifestName: "otzaria-release-manifest.json"
        )
        func place(_ target: URL, source: String) throws {
            try writePrivateFile(try Data(contentsOf: fixture(overrides[target.lastPathComponent] ?? source)), to: target)
        }
        try place(bundle.sums, source: "SHA256SUMS")
        try place(bundle.sumsSignature, source: "SHA256SUMS.asc")
        try place(bundle.key, source: "otzaria-release-signing-key.asc")
        try place(bundle.manifest, source: "otzaria-release-assets.json")
        try place(bundle.manifestSignature, source: "otzaria-release-assets.json.asc")
        try place(bundle.legacyManifest, source: "otzaria-release-manifest.json")
        return bundle
    }

    private func cachedFile(_ name: String, from source: String? = nil) throws -> URL {
        let cache = work.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        let url = cache.appendingPathComponent(name)
        try Data(contentsOf: fixture(source ?? name)).write(to: url)
        return url
    }

    private func expectFailure(
        _ message: String, _ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try body(), file: file, line: line) { error in
            guard let failure = error as? AssistantError else {
                return XCTFail("not an AssistantError: \(error)", file: file, line: line)
            }
            XCTAssertEqual(failure.message, message, failure.technical, file: file, line: line)
            XCTAssertTrue(failure.signature, file: file, line: line)
        }
    }

    // MARK: - release תקין

    func testGoodReleasePassesAndItsPartsAreAuthenticated() throws {
        let bundle = try makeBundle()
        try verifier.verifyRelease(bundle, isCancelled: { false })
        let parts = [try cachedFile("otzaria-library.part-001"), try cachedFile("otzaria-library.part-002")]
        try verifier.verifyFiles(parts, bundle: bundle, isCancelled: { false })
        // הקבצים הבודדים של המאגר הראשי, כולל מתקין שנחתם גם בחתימת מערכת ההפעלה.
        let single = try cachedFile("otzaria-linux-arm64.deb")
        try verifier.verifyFiles([single], bundle: bundle, isCancelled: { false })
    }

    func testAGoodReleaseGoesThroughThePolicyEndToEnd() throws {
        let manifest = try Data(contentsOf: fixture("otzaria-release-manifest.json"))
        let served: [String: String] = [:]
        let policy = VerificationPolicy(
            pinned: try fingerprint(), verifier: verifier,
            fetch: { [self] url, _ in try Data(contentsOf: fixture(served[url.lastPathComponent] ?? url.lastPathComponent)) },
            workDirectory: work
        )
        let verification = try XCTUnwrap(policy.authenticate(tag: tag, manifestName: "otzaria-release-manifest.json", manifestData: manifest))
        defer { verification.bundle.remove() }
        // ההעתק שאומת הוא בדיוק הבתים שהמסייע קרא.
        XCTAssertEqual(try Data(contentsOf: verification.bundle.legacyManifest), manifest)
        XCTAssertEqual(verification.bundle.tag, tag)
    }

    // MARK: - release שאינו תקין

    func testAttackerSignatureOverTheSameSumsIsRefused() throws {
        let bundle = try makeBundle(overrides: ["SHA256SUMS.asc": "SHA256SUMS.attacker.asc"])
        expectFailure(AssistantError.verifyBadSignature) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testAttackersOwnKeyShippedWithTheReleaseIsNotTheirPin() throws {
        let bundle = try makeBundle(overrides: [
            "otzaria-release-signing-key.asc": "attacker-key.asc", "SHA256SUMS.asc": "SHA256SUMS.attacker.asc",
        ])
        expectFailure(AssistantError.verifyUntrustedKey) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testTheRightKeyPinnedToAnotherFingerprintIsRefused() throws {
        let bundle = try makeBundle(pins: [try fingerprint("attacker-key.fingerprint")])
        expectFailure(AssistantError.verifyUntrustedKey) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testATamperedPartIsNotHandedOver() throws {
        let bundle = try makeBundle()
        try verifier.verifyRelease(bundle, isCancelled: { false })
        let part = try cachedFile("otzaria-library.part-001")
        var bytes = try Data(contentsOf: part)
        bytes[0] ^= 0x01
        try bytes.write(to: part)
        expectFailure(AssistantError.verifyMismatch) {
            try verifier.verifyFiles([part], bundle: bundle, isCancelled: { false })
        }
    }

    func testAFileThatIsNotInTheSignedListIsRefused() throws {
        let bundle = try makeBundle()
        let stranger = work.appendingPathComponent("not-in-the-release.bin")
        try Data("hello".utf8).write(to: stranger)
        expectFailure(AssistantError.verifyMismatch) {
            try verifier.verifyFiles([stranger], bundle: bundle, isCancelled: { false })
        }
    }

    func testTheWrongReleaseTagIsRefused() throws {
        let bundle = try makeBundle(tag: "2.0.0+9")
        expectFailure(AssistantError.verifyWrongRelease) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testAnOlderSignedManifestReplayedUnderTheTagIsRefused() throws {
        let bundle = try makeBundle(overrides: [
            "otzaria-release-assets.json": "otzaria-release-assets.old.json",
            "otzaria-release-assets.json.asc": "otzaria-release-assets.old.json.asc",
        ])
        expectFailure(AssistantError.verifyWrongRelease) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testALegacyManifestThatDisagreesWithTheSignedSumsIsRefused() throws {
        let bundle = try makeBundle(overrides: ["otzaria-release-manifest.json": "otzaria-release-manifest.tampered.json"])
        expectFailure(AssistantError.verifyMismatch) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testAMissingSignatureFileFails() throws {
        let bundle = try makeBundle()
        try FileManager.default.removeItem(at: bundle.sumsSignature)
        expectFailure(AssistantError.verifyUnreadable) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
        let bundle2 = try makeBundle()
        try FileManager.default.removeItem(at: bundle2.manifestSignature)
        expectFailure(AssistantError.verifyUnreadable) {
            try verifier.verifyRelease(bundle2, isCancelled: { false })
        }
    }

    func testAnEmptyPinListIsRefusedByTheVerifierItself() throws {
        // הגנה בעומק: גם אם אכיפה "ריקה" הייתה מגיעה למאמת, הוא אינו סומך על אף מפתח.
        let bundle = try makeBundle(pins: [])
        expectFailure(AssistantError.verifyUntrustedKey) {
            try verifier.verifyRelease(bundle, isCancelled: { false })
        }
    }

    func testAnAttackerReleaseThroughThePolicyLeavesNothingBehind() throws {
        let manifest = try Data(contentsOf: fixture("otzaria-release-manifest.json"))
        let policy = VerificationPolicy(
            pinned: try fingerprint(), verifier: verifier,
            fetch: { [self] url, _ in
                let name = url.lastPathComponent == "SHA256SUMS.asc" ? "SHA256SUMS.attacker.asc" : url.lastPathComponent
                return try Data(contentsOf: fixture(name))
            },
            workDirectory: work
        )
        XCTAssertThrowsError(try policy.authenticate(tag: tag, manifestName: "otzaria-release-manifest.json", manifestData: manifest)) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyBadSignature)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.path), [])
    }

    func testAMissingSignatureAssetThroughThePolicyIsUnsigned() throws {
        let manifest = try Data(contentsOf: fixture("otzaria-release-manifest.json"))
        let policy = VerificationPolicy(
            pinned: try fingerprint(), verifier: verifier,
            fetch: { url, _ in
                if url.lastPathComponent == "otzaria-release-assets.json.asc" {
                    throw AssistantError(AssistantError.cannotConnect, technical: "\(url): HTTP 404")
                }
                return try Data(contentsOf: self.fixture(url.lastPathComponent))
            },
            workDirectory: work
        )
        XCTAssertThrowsError(try policy.authenticate(tag: tag, manifestName: "otzaria-release-manifest.json", manifestData: manifest)) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyUnsigned)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: work.path), [])
    }
}
