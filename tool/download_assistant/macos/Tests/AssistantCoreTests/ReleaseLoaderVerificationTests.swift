import Foundation
import XCTest
@testable import AssistantCore

/// מגיש תשובות מוכנות לכתובות הנכסים, בלי רשת. כל בקשה נרשמת.
final class StubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var responses: [String: (Int, Data)] = [:]
    private static var requested: [String] = []

    static func reset(_ responses: [String: (Int, Data)]) {
        lock.lock()
        self.responses = responses
        requested = []
        lock.unlock()
    }

    static var requestedURLs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return requested
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.lock.lock()
        Self.requested.append(url.absoluteString)
        let reply = Self.responses[url.absoluteString]
        Self.lock.unlock()
        let (status, data) = reply ?? (404, Data())
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class RecordingVerifier: ReleaseVerifying {
    var releaseCalls = 0
    var copySeen: Data?
    var failure: AssistantError?

    func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        releaseCalls += 1
        copySeen = try? Data(contentsOf: bundle.legacyManifest)
        if let failure = failure { throw failure }
    }

    func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {}
}

/// ReleaseLoader עם כתובות GitHub אמיתיות ו-URLProtocol מדומה: שני המצבים של רשימת הטביעות.
final class ReleaseLoaderVerificationTests: XCTestCase {
    private static let manifestFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // AssistantCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // macos
        .deletingLastPathComponent() // download_assistant
        .appendingPathComponent("fixtures/release-manifest.json")

    private let tag = "1.0.0+5"
    private let base = "https://github.com/Otzaria/otzaria/releases/download/1.0.0%2B5/"
    private var work: URL!
    private var manifestData: Data!
    private var signatureFetches: [String] = []

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory
            .appendingPathComponent("otzaria-loader-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        manifestData = try Data(contentsOf: Self.manifestFile)
        signatureFetches = []
        // ה-API אינו זמין (כמו ב-IP משותף): נשאר התג המוטבע והנכס נקרא ישירות. רק המניפסט קיים.
        StubURLProtocol.reset([base + "otzaria-release-manifest.json": (200, manifestData)])
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: work)
    }

    private func policy(pinned: String, verifier: ReleaseVerifying, notFound: Set<String> = []) -> VerificationPolicy {
        VerificationPolicy(
            pinned: pinned, verifier: verifier,
            fetch: { [self] url, _ in
                signatureFetches.append(url.lastPathComponent)
                if notFound.contains(url.lastPathComponent) {
                    throw AssistantError(AssistantError.cannotConnect, technical: "\(url): HTTP 404")
                }
                return Data("signed content of \(url.lastPathComponent)".utf8)
            },
            workDirectory: work
        )
    }

    private func load(_ policy: VerificationPolicy) -> Result<LoadedRelease, AssistantError> {
        let loader = ReleaseLoader(verification: policy, protocolClasses: [StubURLProtocol.self])
        let done = expectation(description: "loaded")
        var outcome: Result<LoadedRelease, AssistantError>?
        loader.load(embeddedTag: tag) { result in
            outcome = result
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return outcome ?? .failure(AssistantError("no completion", technical: "timeout"))
    }

    private func entries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: work.path)) ?? []
    }

    /// אכיפה כבויה: אותה טעינה כמו קודם — המניפסט מפוענח, ושום קובץ חתימה אינו מתבקש ושום מאמת אינו רץ.
    func testEmptyPinListLoadsExactlyAsBefore() throws {
        let verifier = RecordingVerifier()
        let release = try load(policy(pinned: "", verifier: verifier)).get()
        XCTAssertNil(release.verification)
        XCTAssertEqual(release.tag, tag)
        XCTAssertEqual(release.manifest, try ReleaseManifest.parse(manifestData))
        XCTAssertEqual(verifier.releaseCalls, 0)
        XCTAssertEqual(signatureFetches, [])
        let requested = StubURLProtocol.requestedURLs
        XCTAssertFalse(requested.contains { $0.contains("SHA256SUMS") || $0.hasSuffix(".asc") || $0.contains("signing-key") }, "\(requested)")
        XCTAssertTrue(requested.contains(base + "otzaria-release-manifest.json"))
        XCTAssertEqual(entries(), [])
    }

    func testEnforcedLoadVerifiesTheCopyAndParsesFromIt() throws {
        let verifier = RecordingVerifier()
        let release = try load(policy(pinned: "8CD32ACD090888A803301F6239B67ADB368D2C4C", verifier: verifier)).get()
        defer { release.verification?.bundle.remove() }
        let verification = try XCTUnwrap(release.verification)
        XCTAssertEqual(verifier.releaseCalls, 1)
        XCTAssertEqual(verifier.copySeen, manifestData, "the verifier saw the very bytes that were parsed")
        XCTAssertEqual(try Data(contentsOf: verification.bundle.legacyManifest), manifestData)
        XCTAssertEqual(release.manifest, try ReleaseManifest.parse(manifestData))
        XCTAssertEqual(signatureFetches, [
            "SHA256SUMS", "SHA256SUMS.asc", "otzaria-release-signing-key.asc",
            "otzaria-release-assets.json", "otzaria-release-assets.json.asc",
        ])
        // המניפסט עצמו ירד פעם אחת בלבד: אין הורדה שנייה כדי לפענח.
        XCTAssertEqual(StubURLProtocol.requestedURLs.filter { $0 == base + "otzaria-release-manifest.json" }.count, 1)
    }

    func testEnforcedLoadStopsWhenTheVerifierRefuses() throws {
        let verifier = RecordingVerifier()
        verifier.failure = VerifierExit.error(code: 11, detail: "bad signature")
        let result = load(policy(pinned: "8CD32ACD090888A803301F6239B67ADB368D2C4C", verifier: verifier))
        guard case .failure(let error) = result else { return XCTFail("a bad signature must stop the load") }
        XCTAssertEqual(error.message, AssistantError.verifyBadSignature)
        XCTAssertTrue(error.signature)
        XCTAssertEqual(entries(), [], "nothing is left behind")
    }

    func testEnforcedLoadStopsWhenASignatureAssetIsMissing() throws {
        let verifier = RecordingVerifier()
        let result = load(policy(
            pinned: "8CD32ACD090888A803301F6239B67ADB368D2C4C", verifier: verifier, notFound: ["SHA256SUMS.asc"]
        ))
        guard case .failure(let error) = result else { return XCTFail("a missing signature must stop the load") }
        XCTAssertEqual(error.message, AssistantError.verifyUnsigned)
        XCTAssertEqual(verifier.releaseCalls, 0, "no unverified fallback")
        XCTAssertEqual(entries(), [])
    }

    func testEnforcedLoadWithoutTheBundledVerifierStopsBeforeAnyDownload() throws {
        let result = load(policy(pinned: "8CD32ACD090888A803301F6239B67ADB368D2C4C", verifier: UnavailableVerifier()))
        guard case .failure(let error) = result else { return XCTFail("a missing verifier must stop the load") }
        XCTAssertEqual(error.message, AssistantError.verifyToolMissing)
        XCTAssertEqual(signatureFetches, [])
    }
}
