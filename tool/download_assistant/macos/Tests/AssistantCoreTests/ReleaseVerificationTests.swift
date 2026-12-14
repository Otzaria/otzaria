import CryptoKit
import Foundation
import XCTest
@testable import AssistantCore

/// מאמת מדומה: רושם כל קריאה, ואפשר לגרום לו להיכשל. הבדיקות עם המאמת האמיתי ב-RealVerifierTests.
private final class SpyVerifier: ReleaseVerifying {
    var releaseCalls: [SignedReleaseBundle] = []
    var fileCalls: [[URL]] = []
    var failure: AssistantError?
    var onFiles: (([URL]) -> Void)?
    var onRelease: ((SignedReleaseBundle) -> Void)?

    func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        releaseCalls.append(bundle)
        onRelease?(bundle)
        if let failure = failure { throw failure }
    }

    func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        fileCalls.append(files)
        onFiles?(files)
        if let failure = failure { throw failure }
    }
}

private let pinA = "8CD32ACD090888A803301F6239B67ADB368D2C4C"
private let pinB = "0123456789ABCDEF0123456789ABCDEF01234567"

final class ReleaseVerificationTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("otzaria-verify-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func entries(_ url: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    }

    private func mode(_ url: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    }

    // MARK: - טביעות מקובעות

    func testPinnedFingerprintsParsing() {
        XCTAssertEqual(PinnedFingerprints.parse("").fingerprints, [])
        XCTAssertNil(PinnedFingerprints.parse("").error)
        XCTAssertEqual(PinnedFingerprints.parse("  \n").fingerprints, [])
        let two = PinnedFingerprints.parse("\(pinA) \(pinB.lowercased()) \(pinA)")
        XCTAssertEqual(two.fingerprints, [pinA, pinB])
        XCTAssertNil(two.error)
        // כל ערך פגום הופך את הכול לשגיאה — אף פעם לא ל"אין טביעות" (שהיה מבטל את האכיפה).
        for bad in ["XYZ", String(pinA.dropLast()), pinA + "0", "\(pinA) nope", "\(pinA)\u{200B}"] {
            let parsed = PinnedFingerprints.parse(bad)
            XCTAssertEqual(parsed.fingerprints, [], bad)
            XCTAssertNotNil(parsed.error, bad)
        }
    }

    // MARK: - אכיפה כבויה: בדיוק כמו היום

    func testEmptyPinListNeverFetchesAndNeverRunsTheVerifier() throws {
        let spy = SpyVerifier()
        var fetched: [URL] = []
        let policy = VerificationPolicy(
            pinned: "", verifier: spy,
            fetch: { url, _ in
                fetched.append(url)
                return Data()
            },
            workDirectory: directory
        )
        XCTAssertFalse(policy.isEnforced)
        let result = try policy.authenticate(tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: Data("{}".utf8))
        XCTAssertNil(result)
        XCTAssertEqual(fetched, [])
        XCTAssertEqual(spy.releaseCalls.count, 0)
        XCTAssertEqual(spy.fileCalls.count, 0)
        XCTAssertEqual(entries(directory), [], "no private directory is created either")
    }

    func testProductionPolicyWithoutPinsIsTheDisabledPolicy() {
        // גם כשאין מאמת כלל ב-.app (הבנייה של היום): בלי טביעות אין אפילו חיפוש.
        let policy = VerificationPolicy.production(pinned: "", resourcesURL: directory, environment: [:])
        XCTAssertFalse(policy.isEnforced)
        XCTAssertTrue(policy.verifier is UnavailableVerifier)
    }

    func testProductionPolicyWithPinsButNoVerifierRefuses() throws {
        let policy = VerificationPolicy.production(
            pinned: pinA, resourcesURL: directory, environment: [:]
        )
        XCTAssertTrue(policy.isEnforced)
        XCTAssertTrue(policy.verifier is UnavailableVerifier)
        XCTAssertThrowsError(try policy.verifier.verifyRelease(
            SignedReleaseBundle(tag: "t", directory: directory, fingerprints: [pinA], legacyManifestName: "m.json"),
            isCancelled: { false }
        )) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyToolMissing)
        }
    }

    func testMalformedPinListIsEnforcementThatFailsNotNoEnforcement() throws {
        let spy = SpyVerifier()
        var fetches = 0
        let policy = VerificationPolicy(
            pinned: "not-a-fingerprint", verifier: spy, fetch: { _, _ in fetches += 1; return Data() },
            workDirectory: directory
        )
        XCTAssertTrue(policy.isEnforced)
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "m.json", manifestData: Data())) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyBadConfiguration)
        }
        XCTAssertEqual(fetches, 0)
        XCTAssertEqual(spy.releaseCalls.count, 0)
    }

    // MARK: - אכיפה: הורדה, תיקייה פרטית, העתק המניפסט

    func testEnforcedDownloadsTheFiveAssetsIntoAPrivateDirectoryAndVerifiesTheCopy() throws {
        let spy = SpyVerifier()
        var requested: [(String, Int)] = []
        let manifestBytes = Data("{\"schemaVersion\":1}".utf8)
        var copySeenByVerifier: Data?
        spy.onRelease = { copySeenByVerifier = try? Data(contentsOf: $0.legacyManifest) }
        let policy = VerificationPolicy(
            pinned: "\(pinA) \(pinB)", verifier: spy,
            fetch: { url, limit in
                requested.append((url.absoluteString, limit))
                return Data("content of \(url.lastPathComponent)".utf8)
            },
            workDirectory: directory
        )
        let result = try XCTUnwrap(policy.authenticate(
            tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: manifestBytes
        ))
        let base = "https://github.com/Otzaria/otzaria/releases/download/1.0.0+5/"
        XCTAssertEqual(requested.map { $0.0 }, [
            base + "SHA256SUMS", base + "SHA256SUMS.asc", base + "otzaria-release-signing-key.asc",
            base + "otzaria-release-assets.json", base + "otzaria-release-assets.json.asc",
        ])
        // תקרות הגודל הן אלה של המאמת עצמו.
        XCTAssertEqual(requested.map { $0.1 }, [8 << 20, 64 << 10, 256 << 10, 8 << 20, 64 << 10])
        XCTAssertEqual(spy.releaseCalls.count, 1)
        let bundle = result.bundle
        XCTAssertEqual(copySeenByVerifier, manifestBytes, "the verifier gets the exact bytes that are parsed")
        XCTAssertEqual(try Data(contentsOf: bundle.legacyManifest), manifestBytes)
        XCTAssertEqual(bundle.legacyManifest.lastPathComponent, "otzaria-release-manifest.json")
        XCTAssertEqual(bundle.fingerprints, [pinA, pinB])
        XCTAssertEqual(bundle.tag, "1.0.0+5")
        // התיקייה פרטית (0700), הקבצים 0600, והיא תחת תיקיית העבודה שהוגדרה.
        XCTAssertEqual(bundle.directory.deletingLastPathComponent().path, directory.path)
        XCTAssertEqual(mode(bundle.directory), 0o700)
        for url in [bundle.sums, bundle.sumsSignature, bundle.key, bundle.manifest, bundle.manifestSignature, bundle.legacyManifest] {
            XCTAssertEqual(mode(url), 0o600, url.lastPathComponent)
        }
        bundle.remove()
        XCTAssertEqual(entries(directory), [])
    }

    func testPrivateDirectoryModeIsExactlyOwnerOnly() throws {
        let previous = umask(0)
        defer { umask(previous) }
        let created = try makePrivateDirectory(under: directory)
        XCTAssertEqual(mode(created), 0o700, "even with umask 0 the directory is not group/world accessible")
    }

    func testAMissingSignatureAssetIsUnsignedNotOffline() throws {
        let spy = SpyVerifier()
        let policy = VerificationPolicy(
            pinned: pinA, verifier: spy,
            fetch: { url, _ in
                if url.lastPathComponent == "SHA256SUMS.asc" {
                    throw AssistantError(AssistantError.cannotConnect, technical: "\(url): HTTP 404")
                }
                return Data("x".utf8)
            },
            workDirectory: directory
        )
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: Data())) { error in
            let failure = error as? AssistantError
            XCTAssertEqual(failure?.message, AssistantError.verifyUnsigned)
            XCTAssertEqual(failure?.signature, true)
            XCTAssertEqual(failure?.offline, false)
        }
        XCTAssertEqual(spy.releaseCalls.count, 0, "no unverified fallback: the verifier never runs on a partial set")
        XCTAssertEqual(entries(directory), [], "the private directory is removed on failure")
    }

    func testANetworkFailureWhileEnforcedStopsAndLeavesNothing() throws {
        let policy = VerificationPolicy(
            pinned: pinA, verifier: SpyVerifier(),
            fetch: { url, _ in throw AssistantError(AssistantError.cannotConnect, technical: "\(url): offline", offline: true) },
            workDirectory: directory
        )
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: Data())) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.cannotConnect)
        }
        XCTAssertEqual(entries(directory), [])
    }

    func testAVerifierFailureStopsAndRemovesTheDirectory() throws {
        let spy = SpyVerifier()
        spy.failure = VerifierExit.error(code: 11, detail: "bad")
        let policy = VerificationPolicy(pinned: pinA, verifier: spy, fetch: { _, _ in Data("x".utf8) }, workDirectory: directory)
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: Data())) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyBadSignature)
        }
        XCTAssertEqual(entries(directory), [])
    }

    func testEnforcedWithoutTheBundledVerifierRefusesBeforeAnyDownload() throws {
        var fetches = 0
        let policy = VerificationPolicy(
            pinned: pinA, verifier: UnavailableVerifier(), fetch: { _, _ in fetches += 1; return Data("x".utf8) },
            workDirectory: directory
        )
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: Data())) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyToolMissing)
        }
        XCTAssertEqual(fetches, 0, "refused before downloading anything")
        XCTAssertEqual(entries(directory), [])
    }

    func testUnsafeTagOrManifestNameIsRefusedBeforeAnything() throws {
        let policy = VerificationPolicy(
            pinned: pinA, verifier: SpyVerifier(), fetch: { _, _ in XCTFail("no download"); return Data() },
            workDirectory: directory
        )
        for (tag, name) in [("../x", "m.json"), ("1.0.0", "../m.json"), ("a/b", "m.json"), ("1.0.0", "a b.json")] {
            XCTAssertThrowsError(try policy.authenticate(tag: tag, manifestName: name, manifestData: Data()), "\(tag) \(name)")
        }
        XCTAssertEqual(entries(directory), [])
    }

    // MARK: - קודי היציאה

    func testEveryExitCodeMapsToAUserMessage() {
        let expected: [Int32: String] = [
            3: AssistantError.verifyUnreadable,
            10: AssistantError.verifyUnsigned,
            11: AssistantError.verifyBadSignature,
            12: AssistantError.verifyUntrustedKey,
            13: AssistantError.verifyMismatch,
            14: AssistantError.verifyWrongRelease,
            15: AssistantError.verifyMalformed,
            16: AssistantError.verifyRollback,
            2: AssistantError.verifyToolFailed,
            1: AssistantError.verifyToolFailed,
            255: AssistantError.verifyToolFailed,
            -1: AssistantError.verifyToolFailed,
            127: AssistantError.verifyToolFailed,
        ]
        XCTAssertNil(VerifierExit.error(code: 0, detail: ""))
        for (code, message) in expected {
            let error = VerifierExit.error(code: code, detail: "why")
            XCTAssertEqual(error?.message, message, "exit \(code)")
            XCTAssertEqual(error?.signature, true, "exit \(code)")
            XCTAssertEqual(error?.technical, "otzaria_verify exit \(code): why")
            XCTAssertNotNil(AssistantError.english[message], "english for exit \(code)")
        }
        // ושום קוד אינו נהפך ל"הצליח".
        XCTAssertEqual(Set(expected.values).count, 9)
    }

    // MARK: - איתור המאמת

    private func makeExecutable(_ url: URL) throws {
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    func testLocatorPrefersTheOverrideThenResources() throws {
        let resources = directory.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        XCTAssertNil(VerifierLocator.locate(resourcesURL: resources, environment: [:], architecture: "arm64"))
        try makeExecutable(resources.appendingPathComponent("otzaria_verify-x86_64"))
        XCTAssertNil(VerifierLocator.locate(resourcesURL: resources, environment: [:], architecture: "arm64"))
        XCTAssertEqual(
            VerifierLocator.locate(resourcesURL: resources, environment: [:], architecture: "x86_64")?.lastPathComponent,
            "otzaria_verify-x86_64"
        )
        try makeExecutable(resources.appendingPathComponent("otzaria_verify-arm64"))
        XCTAssertEqual(
            VerifierLocator.locate(resourcesURL: resources, environment: [:], architecture: "arm64")?.lastPathComponent,
            "otzaria_verify-arm64"
        )
        try makeExecutable(resources.appendingPathComponent("otzaria_verify"))
        XCTAssertEqual(
            VerifierLocator.locate(resourcesURL: resources, environment: [:], architecture: "arm64")?.lastPathComponent,
            "otzaria_verify"
        )
        let override = directory.appendingPathComponent("elsewhere verify")
        try makeExecutable(override)
        let env = [VerifierLocator.environmentOverride: override.path]
        XCTAssertEqual(VerifierLocator.locate(resourcesURL: resources, environment: env)?.path, override.path)
        // נתיב יחסי או חסר אינו נופל חזרה ל-Resources: ההגדרה גוברת.
        XCTAssertNil(VerifierLocator.locate(resourcesURL: resources, environment: [VerifierLocator.environmentOverride: "relative/verify"]))
        XCTAssertNil(VerifierLocator.locate(resourcesURL: resources, environment: [VerifierLocator.environmentOverride: directory.appendingPathComponent("nope").path]))
        // קובץ שאינו ניתן להרצה אינו מאמת.
        let plain = directory.appendingPathComponent("plain")
        try Data("x".utf8).write(to: plain)
        XCTAssertNil(VerifierLocator.locate(resourcesURL: nil, environment: [VerifierLocator.environmentOverride: plain.path]))
        XCTAssertNil(VerifierLocator.locate(resourcesURL: nil, environment: [:]))
    }

    // MARK: - ווקטור הארגומנטים והרצה דרך Process

    private func bundle(in dir: URL, name: String = "otzaria-release-manifest.json") -> SignedReleaseBundle {
        SignedReleaseBundle(tag: "1.0.0+5", directory: dir, fingerprints: [pinA, pinB], legacyManifestName: name)
    }

    func testReleaseArgumentVectorKeepsEveryValueAsOneElement() {
        let dir = URL(fileURLWithPath: "/tmp/it's a \"dir\" $(x)/y z", isDirectory: true)
        let arguments = VerifierArguments.release(bundle(in: dir))
        XCTAssertEqual(arguments, [
            "verify",
            "--fingerprint", pinA, "--fingerprint", pinB,
            "--sums", "/tmp/it's a \"dir\" $(x)/y z/SHA256SUMS",
            "--sums-sig", "/tmp/it's a \"dir\" $(x)/y z/SHA256SUMS.asc",
            "--key", "/tmp/it's a \"dir\" $(x)/y z/otzaria-release-signing-key.asc",
            "--manifest", "/tmp/it's a \"dir\" $(x)/y z/otzaria-release-assets.json",
            "--manifest-sig", "/tmp/it's a \"dir\" $(x)/y z/otzaria-release-assets.json.asc",
            "--legacy-manifest", "/tmp/it's a \"dir\" $(x)/y z/otzaria-release-manifest.json",
            "--tag", "1.0.0+5",
        ])
    }

    /// סקריפט שרושם את הארגומנטים שקיבל, אחד לשורה, ויוצא עם הקוד המבוקש. אין בו מעטפת בין המסייע למאמת.
    private func fakeVerifier(exitCode: Int32 = 0, stdout: String = "", extra: String = "") throws -> (exe: URL, record: URL) {
        let record = directory.appendingPathComponent("recorded-args-\(UUID().uuidString).txt")
        let exe = directory.appendingPathComponent("fake verify \(UUID().uuidString).sh")
        let script = """
        #!/bin/sh
        for a in "$@"; do printf '%s\\n' "$a" >> '\(record.path)'; done
        printf '%s\\n' "ENV:${OTZARIA_PINNED_FINGERPRINTS-unset}" >> '\(record.path)'
        \(extra)
        printf '%s' '\(stdout)'
        exit \(exitCode)
        """
        try Data(script.utf8).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        return (exe, record)
    }

    private func recorded(_ record: URL) throws -> [String] {
        try String(contentsOf: record, encoding: .utf8).components(separatedBy: "\n").dropLast().map { $0 }
    }

    func testFilesAreCheckedThroughProcessWithoutAShell() throws {
        let (exe, record) = try fakeVerifier()
        let work = directory.appendingPathComponent("work dir", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let pwned = directory.appendingPathComponent("pwned")
        let names = [
            "plain.part-001", "with space.bin", "it's \"quoted\".bin", "semi;colon&amp|pipe.bin",
            "$(touch \(pwned.path)).bin", "`touch \(pwned.path)`.bin", "-leading-dash.bin",
        ]
        let files = names.map { directory.appendingPathComponent("cache dir/\($0)") }
        setenv("OTZARIA_PINNED_FINGERPRINTS", "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF", 1)
        defer { unsetenv("OTZARIA_PINNED_FINGERPRINTS") }
        try BundledVerifier(executable: exe).verifyFiles(files, bundle: bundle(in: work), isCancelled: { false })
        let lines = try recorded(record)
        var expected = VerifierArguments.release(bundle(in: work))
        for file in files { expected += ["--file", file.path] }
        // המשתנה OTZARIA_PINNED_FINGERPRINTS של המאמת אינו עובר אליו (היה מוסיף טביעות).
        XCTAssertEqual(lines, expected + ["ENV:unset"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pwned.path), "nothing is interpreted by a shell")
        XCTAssertEqual(entries(work), [], "the verifier's output files are removed")
    }

    func testLongFileListsGoThroughAListFile() throws {
        let (exe, record) = try fakeVerifier(extra: "cp \"$(printf '%s\\n' \"$@\" | grep -A1 -x -- '--list' | tail -1)\" '\(directory.path)/list-copy.txt'")
        let work = directory.appendingPathComponent("work", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let files = (0..<(VerifierArguments.maxInline + 1)).map { directory.appendingPathComponent("c/part with space \($0)") }
        try BundledVerifier(executable: exe).verifyFiles(files, bundle: bundle(in: work), isCancelled: { false })
        let lines = try recorded(record)
        XCTAssertEqual(lines.last, "ENV:unset")
        XCTAssertFalse(lines.contains("--file"), "no per-file arguments when the list is long")
        XCTAssertEqual(
            Array(lines.suffix(3).dropLast()), ["--list", work.appendingPathComponent("files-to-verify.txt").path]
        )
        let list = try String(contentsOf: directory.appendingPathComponent("list-copy.txt"), encoding: .utf8)
        XCTAssertEqual(list, files.map { $0.path }.joined(separator: "\n") + "\n")
    }

    func testEveryVerifierExitCodeThroughARealProcess() throws {
        let work = directory.appendingPathComponent("w", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let table: [(Int32, String)] = [
            (3, AssistantError.verifyUnreadable), (10, AssistantError.verifyUnsigned),
            (11, AssistantError.verifyBadSignature), (12, AssistantError.verifyUntrustedKey),
            (13, AssistantError.verifyMismatch), (14, AssistantError.verifyWrongRelease),
            (15, AssistantError.verifyMalformed), (16, AssistantError.verifyRollback),
            (2, AssistantError.verifyToolFailed), (99, AssistantError.verifyToolFailed),
        ]
        for (code, message) in table {
            let (exe, _) = try fakeVerifier(exitCode: code, stdout: "{\"ok\":false,\"code\":\"x\",\"detail\":\"the detail\"}")
            XCTAssertThrowsError(try BundledVerifier(executable: exe).verifyRelease(bundle(in: work), isCancelled: { false }), "exit \(code)") { error in
                let failure = error as? AssistantError
                XCTAssertEqual(failure?.message, message, "exit \(code)")
                XCTAssertEqual(failure?.technical, "otzaria_verify exit \(code): the detail")
            }
        }
        // 0 — ממשיכים.
        let (ok, _) = try fakeVerifier(exitCode: 0)
        XCTAssertNoThrow(try BundledVerifier(executable: ok).verifyRelease(bundle(in: work), isCancelled: { false }))
    }

    func testAVerifierThatCannotStartOrCrashesIsAFailureNotAPass() throws {
        let work = directory.appendingPathComponent("w", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        XCTAssertThrowsError(try BundledVerifier(executable: directory.appendingPathComponent("absent")).verifyRelease(bundle(in: work), isCancelled: { false })) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyToolFailed)
        }
        let (crash, _) = try fakeVerifier(extra: "kill -9 $$")
        XCTAssertThrowsError(try BundledVerifier(executable: crash).verifyRelease(bundle(in: work), isCancelled: { false })) { error in
            XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyToolFailed)
            XCTAssertTrue((error as? AssistantError)?.technical.contains("signal") == true)
        }
    }

    func testCancellingStopsTheVerifierProcess() throws {
        let work = directory.appendingPathComponent("w", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let (slow, _) = try fakeVerifier(extra: "sleep 60")
        let started = Date()
        var polls = 0
        XCTAssertThrowsError(try BundledVerifier(executable: slow).verifyRelease(bundle(in: work), isCancelled: {
            polls += 1
            return polls > 1
        })) { error in
            XCTAssertTrue(error is OperationCancelled)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 30)
    }

    // MARK: - ההרצה: אימות הקבצים שירדו

    private func sha(_ data: Data) -> String { hexString(SHA256.hash(data: data)) }

    /// תוכנית של שני קבצים במטמון מוכן: אחד של Otzaria/otzaria בתג הריצה, ואחד ממאגר אחר (כמו מחברי זמננו).
    private func preparedRun(tag: String = "1.0.0+5") throws -> (plan: PreparationPlan, cache: CacheStore, output: URL, main: URL, other: URL) {
        let cache = CacheStore(directory: directory.appendingPathComponent("cache", isDirectory: true))
        try cache.prepare()
        func item(_ name: String, _ content: String, repository: String, itemTag: String) throws -> DownloadItem {
            let data = Data(content.utf8)
            try data.write(to: cache.fileURL(name))
            try cache.writeMarker(name: name, sha256: sha(data))
            return DownloadItem(
                name: name, size: Int64(data.count), sha256: sha(data),
                url: Endpoints.assetURL(repository: repository, tag: itemTag, name: name)!, caption: name
            )
        }
        let main = try item("otzaria-macos.dmg", "the dmg bytes", repository: "Otzaria/otzaria", itemTag: tag)
        let other = try item("zmanenu-offline.tar.zst", "the zmanenu bytes", repository: "Otzaria/zmanenu-library", itemTag: "9")
        let plan = PreparationPlan(
            downloads: [main, other], actions: [.place(main)], outputFiles: [main.name], outputSubfolder: "",
            keptSplitAssets: []
        )
        let output = directory.appendingPathComponent("out", isDirectory: true)
        return (plan, cache, output, cache.fileURL(main.name), cache.fileURL(other.name))
    }

    private func runToCompletion(_ runner: PreparationRunner) -> Result<PreparationResult, Error> {
        let done = expectation(description: "run finished")
        var outcome: Result<PreparationResult, Error>?
        runner.start(update: { _ in }, completion: { result in
            outcome = result
            done.fulfill()
        })
        wait(for: [done], timeout: 60)
        return outcome ?? .failure(AssistantError("no completion", technical: "timeout"))
    }

    func testRunnerWithoutVerificationProducesTheSameFiles() throws {
        let run = try preparedRun()
        let result = runToCompletion(PreparationRunner(plan: run.plan, outputBase: run.output, cache: run.cache))
        let produced = try XCTUnwrap(try? result.get()).producedFiles
        XCTAssertEqual(produced.map { $0.lastPathComponent }, ["otzaria-macos.dmg"])
        XCTAssertEqual(try Data(contentsOf: produced[0]), Data("the dmg bytes".utf8))
    }

    func testRunnerVerifiesOnlyTheReleaseFilesBeforeAnythingIsPlaced() throws {
        let run = try preparedRun()
        let spy = SpyVerifier()
        let bundleDir = directory.appendingPathComponent("bundle", isDirectory: true)
        var placedWhenVerified: Bool?
        let destination = run.output.appendingPathComponent("otzaria-macos.dmg")
        spy.onFiles = { _ in placedWhenVerified = FileManager.default.fileExists(atPath: destination.path) }
        let verification = ReleaseVerification(bundle: bundle(in: bundleDir), verifier: spy)
        let result = runToCompletion(PreparationRunner(plan: run.plan, outputBase: run.output, cache: run.cache, verification: verification))
        XCTAssertEqual(try XCTUnwrap(try? result.get()).producedFiles.map { $0.lastPathComponent }, ["otzaria-macos.dmg"])
        XCTAssertEqual(spy.fileCalls, [[run.main]], "the zmanenu file (another repository) is not sent to the verifier")
        XCTAssertEqual(placedWhenVerified, false, "the check happens before the file reaches the output folder")
    }

    func testAMismatchStopsBeforeHandingOverAndDropsTheCachedFile() throws {
        let run = try preparedRun()
        let spy = SpyVerifier()
        spy.failure = VerifierExit.error(code: 13, detail: "otzaria-macos.dmg has SHA-256 aa, the signed list says bb")
        let verification = ReleaseVerification(bundle: bundle(in: directory.appendingPathComponent("b")), verifier: spy)
        let result = runToCompletion(PreparationRunner(plan: run.plan, outputBase: run.output, cache: run.cache, verification: verification))
        guard case .failure(let error) = result else { return XCTFail("a mismatch must fail the run") }
        XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyMismatch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.output.appendingPathComponent("otzaria-macos.dmg").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.main.path), "a file that fails the signed list is not kept in the cache")
        XCTAssertTrue(FileManager.default.fileExists(atPath: run.other.path), "files that were not checked are untouched")
    }

    func testAnyOtherVerifierFailureAlsoStopsTheRun() throws {
        for code: Int32 in [3, 10, 11, 12, 14, 15, 16, 2] {
            let run = try preparedRun()
            let spy = SpyVerifier()
            spy.failure = VerifierExit.error(code: code, detail: "d")
            let verification = ReleaseVerification(bundle: bundle(in: directory.appendingPathComponent("b")), verifier: spy)
            let result = runToCompletion(PreparationRunner(plan: run.plan, outputBase: run.output, cache: run.cache, verification: verification))
            guard case .failure(let error) = result else { return XCTFail("exit \(code) must fail the run") }
            XCTAssertEqual((error as? AssistantError)?.signature, true, "exit \(code)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: run.output.appendingPathComponent("otzaria-macos.dmg").path), "exit \(code)")
            try? FileManager.default.removeItem(at: run.output)
        }
    }

    func testExternalSemanticCacheIsRehashedDespiteAValidMarker() throws {
        let run = try preparedRun()
        let external = run.plan.downloads[1]
        try Data(repeating: 0, count: Int(external.size)).write(to: run.other)
        try run.cache.writeMarker(name: external.name, sha256: external.sha256)
        XCTAssertEqual(run.cache.status(name: external.name, size: external.size, sha256: external.sha256), .ready)
        let plan = PreparationPlan(
            downloads: [external], actions: [.place(external)], outputFiles: [external.name],
            outputSubfolder: "", keptSplitAssets: []
        )
        let verifier = SpyVerifier()
        let verification = ReleaseVerification(bundle: bundle(in: directory), verifier: verifier)
        let result = runToCompletion(PreparationRunner(plan: plan, outputBase: run.output, cache: run.cache, verification: verification))
        guard case .failure(let error) = result else { return XCTFail("unmatched external bytes were placed") }
        XCTAssertEqual((error as? AssistantError)?.message, AssistantError.verifyMismatch)
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.other.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: run.output.appendingPathComponent(external.name).path))
        XCTAssertTrue(verifier.fileCalls.isEmpty)
    }

    func testPartsAbsorbedByAnEarlierAssemblyAreNotSentToTheVerifier() throws {
        let cache = CacheStore(directory: directory.appendingPathComponent("cache", isDirectory: true))
        try cache.prepare()
        // חלק 0 כבר חובר (ונמחק מהמטמון) בהרצה שנקטעה; חלק 1 עדיין במטמון.
        let whole = Data("0123456789abcdefghij".utf8)
        let part0 = whole.subdata(in: 0..<10), part1 = whole.subdata(in: 10..<20)
        let tag = "1.0.0+5"
        func part(_ name: String, _ data: Data) -> DownloadItem {
            DownloadItem(
                name: name, size: Int64(data.count), sha256: sha(data),
                url: Endpoints.assetURL(repository: "Otzaria/otzaria", tag: tag, name: name)!, caption: "lib"
            )
        }
        let item0 = part("lib.part-000", part0), item1 = part("lib.part-001", part1)
        try part1.write(to: cache.fileURL(item1.name))
        try cache.writeMarker(name: item1.name, sha256: item1.sha256)
        let output = directory.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try part0.write(to: output.appendingPathComponent(assemblyPartialName(name: "lib.bin", sha256: sha(whole))))
        let plan = PreparationPlan(
            downloads: [item0, item1],
            actions: [.assemble(name: "lib.bin", size: 20, sha256: sha(whole), caption: "lib", parts: [item0, item1])],
            outputFiles: ["lib.bin"], outputSubfolder: "", keptSplitAssets: []
        )
        let spy = SpyVerifier()
        let verification = ReleaseVerification(bundle: bundle(in: directory.appendingPathComponent("b")), verifier: spy)
        let result = runToCompletion(PreparationRunner(plan: plan, outputBase: output, cache: cache, verification: verification))
        let produced = try XCTUnwrap(try? result.get()).producedFiles
        XCTAssertEqual(try Data(contentsOf: produced[0]), whole)
        XCTAssertEqual(spy.fileCalls, [[cache.fileURL(item1.name)]])
    }
}
