import Foundation
import XCTest
@testable import AssistantCore

final class RealLibraryMetadataTests: XCTestCase {
    private var work: URL!
    private var fixtures: URL!
    private var verifier: BundledVerifier!

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["OTZARIA_ASSISTANT_FIXTURES"],
              let binary = VerifierLocator.locate(resourcesURL: nil, environment: environment)
        else {
            if environment["OTZARIA_REQUIRE_E2E"] == "1" {
                XCTFail("metadata tests require OTZARIA_VERIFY_BIN and OTZARIA_ASSISTANT_FIXTURES")
            }
            throw XCTSkip("set OTZARIA_VERIFY_BIN and OTZARIA_ASSISTANT_FIXTURES for compiled metadata verification")
        }
        fixtures = URL(fileURLWithPath: path, isDirectory: true)
        verifier = BundledVerifier(executable: binary)
        work = FileManager.default.temporaryDirectory.appendingPathComponent("ledger-native-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let work = work { try FileManager.default.removeItem(at: work) }
    }

    func testCompiledVerifierKeepsSharedHighWaterAndOmitsRejectedSemanticFallback() throws {
        let permanent = try Data(contentsOf: fixtures.appendingPathComponent("otzaria-release-manifest.json"))
        let fingerprint = try String(contentsOf: fixtures.appendingPathComponent("key.fingerprint")).trimmingCharacters(in: .whitespacesAndNewlines)
        let state = work.appendingPathComponent("מצב קבוע [1]/library_metadata_state.json")
        for (index, sequence) in [5, 6, 5, 7, 8, 4].enumerated() {
            let documents = fixtures.appendingPathComponent("ledger/meta-\(sequence)")
            let ledgerTag = try String(contentsOf: documents.appendingPathComponent("issuance-tag.txt")).trimmingCharacters(in: .whitespacesAndNewlines)
            let before = try? Data(contentsOf: state)
            let policy = VerificationPolicy(
                pinned: fingerprint, verifier: verifier,
                fetch: { [self] url, _ in try Data(contentsOf: fixtures.appendingPathComponent(url.lastPathComponent)) },
                workDirectory: work,
                libraryMetadata: LibraryMetadataPolicy(minimumSequence: 5, state: state, documentDirectory: documents, ledgerTag: ledgerTag)
            )
            let verification = try XCTUnwrap(try policy.authenticate(
                tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: permanent
            ))
            defer { verification.bundle.remove() }
            let selected = try ReleaseManifest.parse(policy.selectedManifest(permanent, verification: verification))
            let ids = selected.components.map(\.id)
            XCTAssertTrue(ids.contains("otzaria-windows"))
            XCTAssertTrue(ids.contains("otzaria-library"))
            XCTAssertFalse(ids.contains("semantic-model-old"))
            XCTAssertEqual(ids.contains("semantic-model"), index < 2, "sequence \(sequence)")
            let after = try Data(contentsOf: state)
            if index >= 2 { XCTAssertEqual(after, before, "rejection must not change the accepted state") }
            if index == 1 { XCTAssertNotEqual(after, before, "the newer issuance must be saved") }
            XCTAssertEqual(try Data(contentsOf: verification.bundle.legacyManifest), permanent)
            try verifier.verifyFiles(
                [fixtures.appendingPathComponent("otzaria-windows.exe")],
                bundle: verification.bundle, isCancelled: { false }
            )
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: verification.bundle.directory.path).contains {
                $0.hasPrefix("ledger-selected-")
            })
        }
    }

    func testNoDocumentPreservesApplicationAndLibraryWithoutAnyOldSemanticOffer() throws {
        let permanent = try Data(contentsOf: fixtures.appendingPathComponent("otzaria-release-manifest.json"))
        let fingerprint = try String(contentsOf: fixtures.appendingPathComponent("key.fingerprint")).trimmingCharacters(in: .whitespacesAndNewlines)
        let state = work.appendingPathComponent("state.json")
        let policy = VerificationPolicy(
            pinned: fingerprint, verifier: verifier,
            fetch: { [self] url, _ in try Data(contentsOf: fixtures.appendingPathComponent(url.lastPathComponent)) },
            workDirectory: work,
            libraryMetadata: LibraryMetadataPolicy(minimumSequence: 5, state: state, documentDirectory: work.appendingPathComponent("missing"), ledgerTag: "missing")
        )
        let verification = try XCTUnwrap(try policy.authenticate(
            tag: "1.0.0+5", manifestName: "otzaria-release-manifest.json", manifestData: permanent
        ))
        defer { verification.bundle.remove() }
        let selected = try ReleaseManifest.parse(policy.selectedManifest(permanent, verification: verification))
        XCTAssertEqual(selected.components.map(\.id), ["otzaria-windows", "otzaria-windows-full", "otzaria-library", "zmanenu"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
    }
}
