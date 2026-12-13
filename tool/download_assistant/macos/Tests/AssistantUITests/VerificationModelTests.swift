import AssistantCore
@testable import AssistantUI
import XCTest

/// הרצה מדומה: מסיימת מיד בתוצאה שנקבעה, בלי רשת ובלי דיסק.
private final class FakeRunner: PreparationRunning {
    var outcome: Result<PreparationResult, Error>
    var started = 0

    init(_ outcome: Result<PreparationResult, Error>) {
        self.outcome = outcome
    }

    func start(
        update: @escaping (PreparationStatus) -> Void,
        completion: @escaping (Result<PreparationResult, Error>) -> Void
    ) {
        started += 1
        completion(outcome)
    }

    func cancel() {}
    func setEstimatorPaused(_ paused: Bool) {}
}

private struct NoopVerifier: ReleaseVerifying {
    func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {}
    func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {}
}

final class VerificationModelTests: XCTestCase {
    private static let manifestURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("fixtures/release-manifest.json")

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("otzaria-model-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    /// מודל על מניפסט הייחוס, עד מסך "מוכן"; makeRunner מוחלף ברשומה של הארגומנטים.
    private func readyModel(
        _ language: UILanguage = .hebrew, verification: ReleaseVerification?,
        runner: FakeRunner, seen: @escaping (ReleaseVerification?) -> Void
    ) throws -> AssistantModel {
        let manifest = try ReleaseManifest.parse(Data(contentsOf: Self.manifestURL))
        let model = AssistantModel(
            language: language, embeddedTag: "",
            bundleURL: scratch.appendingPathComponent("A.app")
        )
        model.outputBase = scratch
        model.makeRunner = { _, _, verification in
            seen(verification)
            return runner
        }
        model.loaded(manifest, verification: verification)
        model.next() // presets
        model.next() // folder
        model.next() // ready
        XCTAssertEqual(model.page, .ready)
        return model
    }

    private func bundle(tag: String = "1.0.0+5") throws -> SignedReleaseBundle {
        let directory = scratch.appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return SignedReleaseBundle(tag: tag, directory: directory, fingerprints: ["8CD32ACD090888A803301F6239B67ADB368D2C4C"], legacyManifestName: "otzaria-release-manifest.json")
    }

    private func finished() -> Result<PreparationResult, Error> {
        .success(PreparationResult(
            outputDirectory: scratch, producedFiles: [scratch.appendingPathComponent("x.dmg")],
            revealTarget: scratch, keptSplitAssets: []
        ))
    }

    /// בלי אכיפה: ההרצה מקבלת nil, וההתנהגות זהה לזו של היום.
    func testWithoutEnforcementTheRunnerGetsNoVerification() throws {
        var received: [ReleaseVerification?] = []
        let runner = FakeRunner(finished())
        let model = try readyModel(verification: nil, runner: runner) { received.append($0) }
        model.next() // start
        XCTAssertEqual(received.count, 1)
        XCTAssertNil(received[0])
        XCTAssertEqual(runner.started, 1)
        XCTAssertEqual(model.page, .finished)
    }

    func testWithEnforcementTheRunnerGetsTheVerifiedRelease() throws {
        var received: [ReleaseVerification?] = []
        let runner = FakeRunner(finished())
        let signed = ReleaseVerification(bundle: try bundle(tag: "1.0.0+5"), verifier: NoopVerifier())
        let model = try readyModel(verification: signed, runner: runner) { received.append($0) }
        model.next() // start
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received[0]?.bundle.tag, "1.0.0+5")
        XCTAssertEqual(received[0]?.bundle.directory, signed.bundle.directory)
        XCTAssertEqual(model.page, .finished)
    }

    /// כישלון אימות בהרצה: מסך הכישלון עם המשפט הספציפי, ועם גוף ההסבר של אימות — בשתי השפות.
    func testAVerificationFailureShowsItsOwnMessageInBothLanguages() throws {
        for language in [UILanguage.hebrew, .english] {
            let failure = VerifierExit.error(code: 13, detail: "otzaria-macos.dmg has SHA-256 aa, the signed list says bb")!
            let runner = FakeRunner(.failure(failure))
            let signed = ReleaseVerification(bundle: try bundle(), verifier: NoopVerifier())
            let model = try readyModel(language, verification: signed, runner: runner) { _ in }
            model.next() // start -> failure
            XCTAssertEqual(model.page, .failure)
            XCTAssertEqual(model.failure, .run)
            XCTAssertEqual(model.error?.signature, true)
            XCTAssertEqual(model.error?.technical, "otzaria_verify exit 13: otzaria-macos.dmg has SHA-256 aa, the signed list says bb")
            XCTAssertEqual(model.failureBody, model.strings(.verifyFailedBody))
            XCTAssertNotEqual(model.failureBody, model.strings(.runFailedBody))
            let expectedTitle = language == .english
                ? "The contents of the release or one of its files doesn't match the signed list, so the download was stopped"
                : "תוכן הגרסה או אחד הקבצים אינו תואם לרשימה החתומה, ולכן ההורדה נעצרה"
            XCTAssertEqual(model.failureTitle, expectedTitle)
        }
    }

    /// כישלון רגיל (בלי חתימה) נשאר כפי שהיה.
    func testAnOrdinaryRunFailureKeepsTheOldBody() throws {
        let runner = FakeRunner(.failure(AssistantError(AssistantError.saveFailed, technical: "disk")))
        let model = try readyModel(verification: nil, runner: runner) { _ in }
        model.next()
        XCTAssertEqual(model.page, .failure)
        XCTAssertEqual(model.failureBody, model.strings(.runFailedBody))
    }

    func testCleanupRemovesThePrivateDirectoryAndSoDoesALaterLoad() throws {
        let first = ReleaseVerification(bundle: try bundle(), verifier: NoopVerifier())
        let model = try readyModel(verification: first, runner: FakeRunner(finished())) { _ in }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.bundle.directory.path))
        // טעינה חוזרת מחליפה את ההעתק: הישן נמחק.
        let second = ReleaseVerification(bundle: try bundle(tag: "1.0.1+6"), verifier: NoopVerifier())
        model.loaded(try ReleaseManifest.parse(Data(contentsOf: Self.manifestURL)), verification: second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.bundle.directory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.bundle.directory.path))
        model.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.bundle.directory.path))
    }

    func testSignatureStringsAndTitleExistInBothLanguages() {
        for message in [
            AssistantError.verifyUnsigned, AssistantError.verifyBadSignature, AssistantError.verifyUntrustedKey,
            AssistantError.verifyMismatch, AssistantError.verifyWrongRelease, AssistantError.verifyMalformed,
            AssistantError.verifyRollback, AssistantError.verifyUnreadable, AssistantError.verifyToolMissing,
            AssistantError.verifyToolFailed, AssistantError.verifyBadConfiguration,
        ] {
            XCTAssertNotNil(AssistantError.english[message], message)
        }
        XCTAssertEqual(
            PreparationStatus.englishTitles[PreparationStatus.verifyingSignatureTitle], "Checking the digital signature"
        )
        XCTAssertNotNil(Strings.hebrew[.verifyFailedBody])
        XCTAssertNotNil(Strings.english[.verifyFailedBody])
    }
}
