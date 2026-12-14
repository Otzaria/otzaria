import Foundation
import XCTest
@testable import AssistantCore

private final class MetadataVerifier: ReleaseVerifying, LibraryMetadataVerifying {
    var calls = 0
    var selected = Data()
    var failure: Error?
    var observedLibraryTag: String?
    func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {}
    func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {}
    func selectLibraryMetadata(
        _ bundle: SignedReleaseBundle, libraryTag: String, policy: LibraryMetadataPolicy, isCancelled: () -> Bool
    ) throws -> Data {
        calls += 1
        observedLibraryTag = libraryTag
        if let failure = failure { throw failure }
        return selected
    }
}

final class LibraryMetadataTests: XCTestCase {
    private let pin = "8CD32ACD090888A803301F6239B67ADB368D2C4C"
    private var work: URL!

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("native-metadata-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let work = work { try FileManager.default.removeItem(at: work) }
    }

    private func manifest(semantic: String) throws -> Data {
        let names = [("app", "application"), ("library", "library"), (semantic, "semantic-model"), ("vectors", "semantic-vectors")]
        let components: [[String: Any]] = names.map { name, type in
            ["id": name, "name": name, "type": type, "required": false, "assets": [
                ["kind": "single", "repository": "Otzaria/otzaria", "releaseTag": "1.0.0+5",
                 "name": name + ".bin", "size": 5, "sha256": String(repeating: "a", count: 64)]
            ]]
        }
        return try JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "releaseTag": "1.0.0+5", "releaseVersion": "1.0.0",
            "libraryReleaseTag": "v42-20261206004418", "components": components,
        ])
    }

    private func bundle() -> SignedReleaseBundle {
        SignedReleaseBundle(tag: "1.0.0+5", directory: work, fingerprints: [pin], legacyManifestName: "otzaria-release-manifest.json")
    }

    func testDisabledPolicyDoesNotSelectOrTouchState() throws {
        let verifier = MetadataVerifier()
        let state = work.appendingPathComponent("state.json")
        let policy = VerificationPolicy(
            pinned: pin, verifier: verifier, libraryMetadata: LibraryMetadataPolicy(minimumSequence: 0, state: state)
        )
        let permanent = try manifest(semantic: "old-model")
        XCTAssertEqual(try policy.selectedManifest(permanent, verification: nil), permanent)
        XCTAssertEqual(verifier.calls, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path))
    }

    func testAcceptedSelectionKeepsOriginalBundleForApplicationVerification() throws {
        let verifier = MetadataVerifier()
        verifier.selected = try manifest(semantic: "new-model")
        let permanent = try manifest(semantic: "old-model")
        try permanent.write(to: bundle().legacyManifest)
        let policy = VerificationPolicy(pinned: pin, verifier: verifier, libraryMetadata: LibraryMetadataPolicy(minimumSequence: 5))
        let verification = ReleaseVerification(bundle: bundle(), verifier: verifier)
        let selected = try policy.selectedManifest(permanent, verification: verification)
        XCTAssertEqual(try ReleaseManifest.parse(selected).components.map(\.id), ["app", "library", "new-model", "vectors"])
        XCTAssertEqual(verifier.observedLibraryTag, "v42-20261206004418")
        XCTAssertEqual(try Data(contentsOf: bundle().legacyManifest), permanent)
    }

    func testUnavailableRejectedAndMalformedMetadataOmitAllOldSemanticComponents() throws {
        let failures: [Error] = [
            URLError(.timedOut),
            AssistantError(AssistantError.verifyRollback, technical: "rejected"),
            AssistantError(AssistantError.verifyMalformed, technical: "expired"),
        ]
        for failure in failures {
            let verifier = MetadataVerifier()
            verifier.failure = failure
            let policy = VerificationPolicy(pinned: pin, verifier: verifier, libraryMetadata: LibraryMetadataPolicy(minimumSequence: 5))
            let selected = try policy.selectedManifest(
                manifest(semantic: "old-model"), verification: ReleaseVerification(bundle: bundle(), verifier: verifier)
            )
            XCTAssertEqual(try ReleaseManifest.parse(selected).components.map(\.id), ["app", "library"])
        }
    }

    func testCancellationIsNotReportedAsAnInstallableFallback() throws {
        let verifier = MetadataVerifier()
        verifier.failure = OperationCancelled()
        let policy = VerificationPolicy(pinned: pin, verifier: verifier, libraryMetadata: LibraryMetadataPolicy(minimumSequence: 5))
        XCTAssertThrowsError(try policy.selectedManifest(
            manifest(semantic: "old-model"), verification: ReleaseVerification(bundle: bundle(), verifier: verifier)
        )) { XCTAssertTrue($0 is OperationCancelled) }
    }

    func testArgumentsScopeDiscoveryAndKeepStateOutsideTheBundle() throws {
        let state = work.appendingPathComponent("מצב קבוע [1]/state.json")
        let policy = LibraryMetadataPolicy(minimumSequence: 5, state: state)
        let args = try VerifierArguments.libraryMetadata(bundle(), libraryTag: "v42", policy: policy, output: work.appendingPathComponent("selected"))
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).map { args[$0 + 1] } }
        XCTAssertTrue(args.contains("--discover"))
        XCTAssertFalse(args.contains("--document"))
        XCTAssertEqual(value("--app-tag"), "1.0.0+5")
        XCTAssertEqual(value("--library-tag"), "v42")
        XCTAssertEqual(value("--state"), state.path)
        XCTAssertEqual(value("--manifest"), bundle().legacyManifest.path)
        XCTAssertEqual(value("--minimum-sequence"), "5")
        XCTAssertEqual(
            LibraryMetadataPolicy.defaultState(environment: ["HOME": "/Users/test"]).path,
            "/Users/test/Library/Application Support/otzaria/library_metadata_state.json"
        )
    }

    func testLedgerCannotEnableWithoutPinnedKeysOrPositiveFloor() throws {
        let policy = VerificationPolicy.production(
            pinned: "", resourcesURL: work, environment: [:], libraryMetadataMinimumSequence: 5
        )
        XCTAssertTrue(policy.isEnforced)
        XCTAssertThrowsError(try policy.authenticate(tag: "1.0.0+5", manifestName: "manifest.json", manifestData: Data()))
        for floor in [Int64(0), -1, 9_007_199_254_740_992] {
            XCTAssertThrowsError(try VerifierArguments.libraryMetadata(
                bundle(), libraryTag: "v42", policy: LibraryMetadataPolicy(minimumSequence: floor), output: work.appendingPathComponent("out")
            ))
        }
    }

    func testNonzeroProcessCannotSupplyASelectionAndItsOutputIsRemoved() throws {
        let executable = work.appendingPathComponent("fake verifier")
        let script = """
        #!/bin/sh
        previous=
        for value in "$@"; do
          if [ "$previous" = --output-manifest ]; then printf '{"stale":true}' > "$value"; fi
          previous="$value"
        done
        exit 20
        """
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let verifier = BundledVerifier(executable: executable)
        XCTAssertThrowsError(try verifier.selectLibraryMetadata(
            bundle(), libraryTag: "v42", policy: LibraryMetadataPolicy(minimumSequence: 5, state: work.appendingPathComponent("state")),
            isCancelled: { false }
        ))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: work.path).contains { $0.hasPrefix("ledger-selected-") })
    }
}
