import Foundation

public struct LibraryMetadataPolicy {
    public let minimumSequence: Int64
    public let state: URL?
    public let documentDirectory: URL?
    public let ledgerTag: String?

    public static let disabled = LibraryMetadataPolicy(minimumSequence: 0)
    public var isEnabled: Bool { minimumSequence != 0 }

    public init(minimumSequence: Int64, state: URL? = nil, documentDirectory: URL? = nil, ledgerTag: String? = nil) {
        self.minimumSequence = minimumSequence
        self.state = state
        self.documentDirectory = documentDirectory
        self.ledgerTag = ledgerTag
    }

    public static func defaultState(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        let home = environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/otzaria", isDirectory: true)
            .appendingPathComponent("library_metadata_state.json")
    }
}

public protocol LibraryMetadataVerifying {
    func selectLibraryMetadata(
        _ bundle: SignedReleaseBundle, libraryTag: String, policy: LibraryMetadataPolicy,
        isCancelled: () -> Bool
    ) throws -> Data
}

extension VerificationPolicy {
    public func selectedManifest(
        _ permanent: Data, verification: ReleaseVerification?, isCancelled: () -> Bool = { false }
    ) throws -> Data {
        guard libraryMetadata.isEnabled else { return permanent }
        guard let verification = verification,
              var object = try JSONSerialization.jsonObject(with: permanent) as? [String: Any],
              let components = object["components"] as? [[String: Any]]
        else {
            throw AssistantError(AssistantError.verifyMalformed, technical: "missing verified permanent manifest", signature: true)
        }
        do {
            guard let libraryTag = object["libraryReleaseTag"] as? String,
                  Endpoints.isSafeName(libraryTag),
                  let metadataVerifier = verifier as? LibraryMetadataVerifying
            else {
                throw AssistantError(AssistantError.verifyMalformed, technical: "library metadata unavailable", signature: true)
            }
            let selected = try metadataVerifier.selectLibraryMetadata(
                verification.bundle, libraryTag: libraryTag, policy: libraryMetadata, isCancelled: isCancelled
            )
            _ = try ReleaseManifest.parse(selected)
            return selected
        } catch is OperationCancelled {
            throw OperationCancelled()
        } catch {
            // המניפסט הקבוע עלול להכיל רכיב סמנטי ישן מה-high-water שנשמר.
            object["components"] = components.filter {
                let type = $0["type"] as? String
                return type != "semantic-model" && type != "semantic-vectors"
            }
            return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        }
    }
}

extension VerifierArguments {
    static func libraryMetadata(
        _ bundle: SignedReleaseBundle, libraryTag: String, policy: LibraryMetadataPolicy, output: URL
    ) throws -> [String] {
        guard policy.minimumSequence > 0, policy.minimumSequence <= 9_007_199_254_740_991,
              Endpoints.isSafeName(libraryTag)
        else {
            throw AssistantError(AssistantError.verifyBadConfiguration, technical: "invalid ledger minimum or library tag", signature: true)
        }
        var arguments = ["library-metadata"]
        for fingerprint in bundle.fingerprints { arguments += ["--fingerprint", fingerprint] }
        arguments += [
            "--sums", bundle.sums.path, "--sums-sig", bundle.sumsSignature.path, "--sums-key", bundle.key.path,
            "--manifest", bundle.legacyManifest.path, "--app-tag", bundle.tag, "--library-tag", libraryTag,
            "--state", (policy.state ?? LibraryMetadataPolicy.defaultState()).path,
            "--minimum-sequence", String(policy.minimumSequence), "--output-manifest", output.path,
        ]
        if let directory = policy.documentDirectory {
            guard let tag = policy.ledgerTag, Endpoints.isSafeName(tag) else {
                throw AssistantError(AssistantError.verifyBadConfiguration, technical: "local metadata requires its scoped tag", signature: true)
            }
            arguments += [
                "--document", directory.appendingPathComponent("otzaria-library-metadata.json").path,
                "--document-sig", directory.appendingPathComponent("otzaria-library-metadata.json.asc").path,
                "--document-key", directory.appendingPathComponent(SignedReleaseBundle.keyName).path,
                "--ledger-tag", tag,
            ]
        } else {
            arguments.append("--discover")
        }
        return arguments
    }
}
