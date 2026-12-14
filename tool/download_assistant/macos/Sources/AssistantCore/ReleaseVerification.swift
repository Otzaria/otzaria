import Foundation

// המאמת העצמאי נארז ב-Contents/Resources; טביעות האמון מוטבעות בזמן הבנייה.

/// מקור האמת היחיד לשאלה "האם מאמתים", ומה עושים כדי לאמת.
public struct VerificationPolicy {
    public let fingerprints: [String]
    /// הרשימה המוטבעת אינה תקינה: מתייחסים לזה כאכיפה שנכשלת, לא כאל "אין אכיפה".
    public let configurationError: String?
    public let verifier: ReleaseVerifying
    public let libraryMetadata: LibraryMetadataPolicy
    let fetch: AssetFetcher
    /// התיקייה שבה נוצרת התיקייה הפרטית (0700) של קובצי החתימה.
    let workDirectory: URL

    public typealias AssetFetcher = (URL, Int) throws -> Data

    public var isEnforced: Bool { !fingerprints.isEmpty || configurationError != nil }

    public static let disabled = VerificationPolicy(pinned: "", verifier: UnavailableVerifier())

    public init(
        pinned: String, verifier: ReleaseVerifying,
        fetch: AssetFetcher? = nil,
        workDirectory: URL = FileManager.default.temporaryDirectory,
        libraryMetadata: LibraryMetadataPolicy = .disabled
    ) {
        self.workDirectory = workDirectory
        let parsed = PinnedFingerprints.parse(pinned)
        fingerprints = parsed.fingerprints
        configurationError = parsed.error ?? (
            libraryMetadata.isEnabled && parsed.fingerprints.isEmpty ? "library metadata requires pinned keys" : nil
        )
        self.verifier = verifier
        self.libraryMetadata = libraryMetadata
        self.fetch = fetch ?? { try BoundedDownload.fetch($0, limit: $1) }
    }

    /// הרכבת הפעלה אמיתית: המאמת ב-Resources של ה-.app, או UnavailableVerifier כשחסר.
    /// כשהרשימה ריקה אין אפילו חיפוש של המאמת.
    public static func production(
        pinned: String, resourcesURL: URL? = Bundle.main.resourceURL,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        libraryMetadataMinimumSequence: Int64 = 0
    ) -> VerificationPolicy {
        let parsed = PinnedFingerprints.parse(pinned)
        guard !parsed.fingerprints.isEmpty || parsed.error != nil || libraryMetadataMinimumSequence != 0 else { return .disabled }
        let executable = VerifierLocator.locate(resourcesURL: resourcesURL, environment: environment)
        let verifier: ReleaseVerifying = executable.map { BundledVerifier(executable: $0) } ?? UnavailableVerifier()
        return VerificationPolicy(
            pinned: pinned, verifier: verifier,
            libraryMetadata: LibraryMetadataPolicy(minimumSequence: libraryMetadataMinimumSequence)
        )
    }

    /// הצעד שאחרי טעינת המניפסט: מוריד את קובצי החתימה לתיקייה פרטית, מעתיק אליה את בתי המניפסט
    /// שנקראו, ומריץ את המאמת. nil כשאין אכיפה. כל כישלון זורק — אין המשך בלי אימות.
    /// חוסם: לקרוא מתור רקע, לא מה-main thread ולא מתור ה-delegate של URLSession.
    public func authenticate(
        tag: String, manifestName: String, manifestData: Data, isCancelled: () -> Bool = { false }
    ) throws -> ReleaseVerification? {
        guard isEnforced else { return nil }
        if let configurationError = configurationError {
            throw AssistantError(
                AssistantError.verifyBadConfiguration, technical: "bad pinned fingerprints: \(configurationError)",
                signature: true
            )
        }
        guard Endpoints.isSafeName(tag), Endpoints.isSafeName(manifestName) else {
            throw AssistantError(
                AssistantError.verifyMalformed, technical: "unsafe tag or manifest name", signature: true
            )
        }
        guard verifier.isAvailable else { throw UnavailableVerifier.missing }
        let directory = try makePrivateDirectory(under: workDirectory)
        let bundle = SignedReleaseBundle(
            tag: tag, directory: directory, fingerprints: fingerprints, legacyManifestName: manifestName
        )
        do {
            for asset in SignedReleaseBundle.downloadedAssets {
                guard let url = Endpoints.assetURL(repository: Endpoints.releaseRepository, tag: tag, name: asset.name)
                else {
                    throw AssistantError(
                        AssistantError.verifyMalformed, technical: "unsafe asset name \(asset.name)", signature: true
                    )
                }
                let data = try fetchSignatureAsset(url, limit: asset.limit)
                try writePrivateFile(data, to: bundle.file(asset.name))
            }
            // אותם בתים שנקראו ושיפוענחו: לעולם לא הורדה שנייה של המניפסט.
            try writePrivateFile(manifestData, to: bundle.legacyManifest)
            try verifier.verifyRelease(bundle, isCancelled: isCancelled)
            // המניפסט שמפוענח הוא זה שאומת: ההעתק בדיסק זהה לבתים שבזיכרון.
            guard try Data(contentsOf: bundle.legacyManifest) == manifestData else {
                throw AssistantError(
                    AssistantError.verifyMismatch, technical: "the verified manifest copy changed", signature: true
                )
            }
        } catch {
            bundle.remove()
            throw error
        }
        return ReleaseVerification(bundle: bundle, verifier: verifier)
    }

    /// נכס חתימה שחסר ב-release (404) אינו "אין רשת": ה-release אינו חתום.
    private func fetchSignatureAsset(_ url: URL, limit: Int) throws -> Data {
        do {
            return try fetch(url, limit)
        } catch let error as AssistantError where error.technical.contains("HTTP 404") {
            throw AssistantError(
                AssistantError.verifyUnsigned,
                technical: "\(url.lastPathComponent) is not part of the release (HTTP 404)", signature: true
            )
        }
    }
}

/// מה שנושאים מהטעינה להכנה: התיקייה הפרטית עם הקבצים שאומתו, והמאמת שהריץ אותם.
public struct ReleaseVerification {
    public let bundle: SignedReleaseBundle
    public let verifier: ReleaseVerifying

    public init(bundle: SignedReleaseBundle, verifier: ReleaseVerifying) {
        self.bundle = bundle
        self.verifier = verifier
    }
}

/// הקבצים של release חתום בתיקייה פרטית אחת.
public struct SignedReleaseBundle {
    public static let sumsName = "SHA256SUMS"
    public static let sumsSignatureName = "SHA256SUMS.asc"
    public static let keyName = "otzaria-release-signing-key.asc"
    public static let manifestName = "otzaria-release-assets.json"
    public static let manifestSignatureName = "otzaria-release-assets.json.asc"

    /// מה שיורד מהגרסה, והתקרה לגודל כל אחד (כמו הגבולות של המאמת עצמו).
    static let downloadedAssets: [(name: String, limit: Int)] = [
        (sumsName, 8 * 1024 * 1024),
        (sumsSignatureName, 64 * 1024),
        (keyName, 256 * 1024),
        (manifestName, 8 * 1024 * 1024),
        (manifestSignatureName, 64 * 1024),
    ]

    public let tag: String
    public let directory: URL
    public let fingerprints: [String]
    /// שם הנכס של המניפסט הישן (otzaria-release-manifest.json): ההעתק נקרא בשמו כדי שימצא ב-SHA256SUMS.
    public let legacyManifestName: String

    public init(tag: String, directory: URL, fingerprints: [String], legacyManifestName: String) {
        self.tag = tag
        self.directory = directory
        self.fingerprints = fingerprints
        self.legacyManifestName = legacyManifestName
    }

    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    public var sums: URL { file(Self.sumsName) }
    public var sumsSignature: URL { file(Self.sumsSignatureName) }
    public var key: URL { file(Self.keyName) }
    public var manifest: URL { file(Self.manifestName) }
    public var manifestSignature: URL { file(Self.manifestSignatureName) }
    public var legacyManifest: URL { file(legacyManifestName) }

    /// מוחק את התיקייה הפרטית. בטוח לקרוא יותר מפעם אחת.
    public func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

// MARK: - טביעות מקובעות

public enum PinnedFingerprints {
    /// `PINNED_FINGERPRINTS` כפי ש-tool/verify/pinned_fingerprints.sh מדפיס: טביעות של 40 ספרות הקס,
    /// מופרדות ברווח. מחזיר אותן באותיות גדולות. תו אחר = error (ולא "אין טביעות").
    public static func parse(_ raw: String) -> (fingerprints: [String], error: String?) {
        let tokens = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "," })
            .map(String.init)
        var result: [String] = []
        for token in tokens {
            guard token.utf8.count == 40, token.utf8.allSatisfy({ isHexByte($0) }) else {
                return ([], "malformed entry '\(token)'")
            }
            let upper = token.uppercased()
            if !result.contains(upper) { result.append(upper) }
        }
        return (result, nil)
    }

    private static func isHexByte(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x46) || (byte >= 0x61 && byte <= 0x66)
    }
}

// MARK: - המאמת

/// התפר שדרכו המודל והבדיקות מחליפים את המאמת האמיתי.
public protocol ReleaseVerifying {
    /// false כשהמאמת חסר: באכיפה עוצרים עוד לפני שמורידים משהו.
    var isAvailable: Bool { get }
    /// חתימת SHA256SUMS והמניפסט החתום, התג, והשוואת המניפסט הישן. זורק AssistantError.
    func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws
    /// כל קובץ מול SHA256SUMS ומול המניפסט החתום (גודל ו-sha256).
    func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws
}

extension ReleaseVerifying {
    public var isAvailable: Bool { true }
}

/// כשהמאמת חסר מה-.app: בכל אכיפה זו שגיאה, ובלי אכיפה לא נקרא.
public struct UnavailableVerifier: ReleaseVerifying {
    public init() {}

    public var isAvailable: Bool { false }

    public func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        throw Self.missing
    }

    public func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        throw Self.missing
    }

    static var missing: AssistantError {
        AssistantError(
            AssistantError.verifyToolMissing, technical: "the otzaria_verify tool is not in the app bundle",
            signature: true
        )
    }
}

public enum VerifierLocator {
    public static let executableName = "otzaria_verify"
    /// משתנה סביבה לבדיקות: נתיב מוחלט למאמת.
    public static let environmentOverride = "OTZARIA_VERIFY_BIN"

    /// הארכיטקטורה של התהליך הזה (לא של המחשב): תהליך שרץ ב-Rosetta צריך את הפרוסה של x86_64.
    public static var currentArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #else
        return "x86_64"
        #endif
    }

    /// קודם הגדרת הבדיקות, אחר כך Resources: `otzaria_verify` (אוניברסלי או יחיד), ואז הפרוסה של
    /// הארכיטקטורה הזאת — קומפילציית `dart compile exe` אינה ניתנת ל-lipo, ולכן נשלחות פרוסות נפרדות.
    public static func locate(
        resourcesURL: URL?, environment: [String: String] = [:], architecture: String = currentArchitecture
    ) -> URL? {
        let fileManager = FileManager.default
        func executable(_ url: URL) -> URL? {
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  fileManager.isExecutableFile(atPath: url.path) else { return nil }
            return url
        }
        if let override = environment[environmentOverride], !override.isEmpty {
            return override.hasPrefix("/") ? executable(URL(fileURLWithPath: override)) : nil
        }
        guard let resources = resourcesURL else { return nil }
        return executable(resources.appendingPathComponent(executableName))
            ?? executable(resources.appendingPathComponent("\(executableName)-\(architecture)"))
    }
}

/// אלה הקודים של tool/verify/otzaria_verify.dart (ראו את הכותרת שלו).
public enum VerifierExit {
    public static func error(code: Int32, detail: String) -> AssistantError? {
        let message: String
        switch code {
        case 0: return nil
        case 3: message = AssistantError.verifyUnreadable
        case 10: message = AssistantError.verifyUnsigned
        case 11: message = AssistantError.verifyBadSignature
        case 12: message = AssistantError.verifyUntrustedKey
        case 13: message = AssistantError.verifyMismatch
        case 14: message = AssistantError.verifyWrongRelease
        case 15: message = AssistantError.verifyMalformed
        case 16: message = AssistantError.verifyRollback
        // 2 (שימוש שגוי) וכל קוד אחר: המאמת עצמו אינו תקין, ולא הקבצים.
        default: message = AssistantError.verifyToolFailed
        }
        return AssistantError(message, technical: "otzaria_verify exit \(code): \(detail)", signature: true)
    }
}

enum VerifierArguments {
    /// שם הקבצים מועבר כפי שהוא, איבר אחד לכל ערך: אין מעטפת ולכן אין ציטוט.
    static func release(_ bundle: SignedReleaseBundle) -> [String] {
        var arguments = ["verify"]
        for fingerprint in bundle.fingerprints {
            arguments += ["--fingerprint", fingerprint]
        }
        arguments += [
            "--sums", bundle.sums.path,
            "--sums-sig", bundle.sumsSignature.path,
            "--key", bundle.key.path,
            "--manifest", bundle.manifest.path,
            "--manifest-sig", bundle.manifestSignature.path,
            "--legacy-manifest", bundle.legacyManifest.path,
            "--tag", bundle.tag,
        ]
        return arguments
    }

    /// עד `maxInline` קבצים כ-`--file`; מעל זה `--list` (קובץ עם נתיב בכל שורה) כדי לא להתקרב לתקרת הארגומנטים.
    static let maxInline = 32

    static func files(_ files: [URL], bundle: SignedReleaseBundle, listFile: URL) -> (arguments: [String], list: String?) {
        var arguments = release(bundle)
        if files.count <= maxInline {
            for file in files { arguments += ["--file", file.path] }
            return (arguments, nil)
        }
        arguments += ["--list", listFile.path]
        return (arguments, files.map { $0.path }.joined(separator: "\n") + "\n")
    }
}

/// מריץ את המאמת כתהליך משנה דרך Foundation Process: בלי מעטפת, מערך ארגומנטים, נתיב מוחלט.
public final class BundledVerifier: ReleaseVerifying, LibraryMetadataVerifying {
    public let executable: URL

    public init(executable: URL) {
        self.executable = executable
    }

    public func verifyRelease(_ bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        try run(VerifierArguments.release(bundle), bundle: bundle, isCancelled: isCancelled)
    }

    public func selectLibraryMetadata(
        _ bundle: SignedReleaseBundle, libraryTag: String, policy: LibraryMetadataPolicy,
        isCancelled: () -> Bool
    ) throws -> Data {
        let selected = bundle.file("ledger-selected-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: selected) }
        let arguments = try VerifierArguments.libraryMetadata(bundle, libraryTag: libraryTag, policy: policy, output: selected)
        try run(arguments, bundle: bundle, isCancelled: isCancelled)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: selected.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.intValue,
              size > 0, size <= 8 * 1024 * 1024
        else {
            throw AssistantError(AssistantError.verifyMalformed, technical: "metadata selection missing or oversized", signature: true)
        }
        return try Data(contentsOf: selected)
    }

    public func verifyFiles(_ files: [URL], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        let list = bundle.file("files-to-verify.txt")
        let built = VerifierArguments.files(files, bundle: bundle, listFile: list)
        if let text = built.list {
            // שורה אחת לנתיב: נתיב עם מעבר שורה אינו ניתן לייצוג ברשימה.
            guard files.allSatisfy({ !$0.path.contains("\n") }) else {
                throw AssistantError(
                    AssistantError.verifyToolFailed, technical: "a file path contains a line break", signature: true
                )
            }
            try writePrivateFile(Data(text.utf8), to: list)
        }
        try run(built.arguments, bundle: bundle, isCancelled: isCancelled)
    }

    /// stdout ו-stderr לקבצים בתיקייה הפרטית ולא לצינורות: פלט ארוך (רשימת קבצים) לא יתקע את התהליך.
    private func run(_ arguments: [String], bundle: SignedReleaseBundle, isCancelled: () -> Bool) throws {
        let out = bundle.file("verifier-stdout-\(UUID().uuidString).txt")
        let err = bundle.file("verifier-stderr-\(UUID().uuidString).txt")
        defer {
            try? FileManager.default.removeItem(at: out)
            try? FileManager.default.removeItem(at: err)
        }
        guard FileManager.default.createFile(atPath: out.path, contents: nil, attributes: [.posixPermissions: 0o600]),
              FileManager.default.createFile(atPath: err.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else {
            throw AssistantError(AssistantError.verifyToolFailed, technical: "cannot create output files", signature: true)
        }
        let outHandle = try FileHandle(forWritingTo: out)
        let errHandle = try FileHandle(forWritingTo: err)
        defer {
            try? outHandle.close()
            try? errHandle.close()
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        // משתנה הסביבה OTZARIA_PINNED_FINGERPRINTS של המאמת היה מוסיף טביעות: לא מעבירים אף OTZARIA_*.
        process.environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("OTZARIA_") }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            throw AssistantError(
                AssistantError.verifyToolFailed, technical: "cannot start \(executable.path): \(error)", signature: true
            )
        }
        while finished.wait(timeout: .now() + 0.2) == .timedOut {
            if isCancelled() {
                process.terminate()
                finished.wait()
                throw OperationCancelled()
            }
        }
        if process.terminationReason == .uncaughtSignal {
            throw AssistantError(
                AssistantError.verifyToolFailed,
                technical: "otzaria_verify was killed by signal \(process.terminationStatus)", signature: true
            )
        }
        let code = process.terminationStatus
        guard code != 0 else { return }
        let detail = Self.detail(stdout: Self.read(out), stderr: Self.read(err))
        throw VerifierExit.error(code: code, detail: detail)!
    }

    private static func read(_ url: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// `detail` מתוך אובייקט ה-JSON היחיד ב-stdout, ובלעדיו ה-stderr.
    static func detail(stdout: String, stderr: String) -> String {
        if let data = stdout.data(using: .utf8),
           let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let detail = object["detail"] as? String, !detail.isEmpty {
            return detail
        }
        return stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - תיקייה וקבצים פרטיים

/// תיקייה חדשה בהרשאות 0700 מתחת לתיקיית הזמנית של המשתמש.
func makePrivateDirectory(under parent: URL = FileManager.default.temporaryDirectory) throws -> URL {
    let directory = parent.appendingPathComponent("otzaria-assistant-\(UUID().uuidString)", isDirectory: true)
    do {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        // umask אינו אמור להרחיב, אבל ההרשאה נקבעת במפורש ונבדקת.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let mode = (try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? NSNumber)?.intValue
        guard mode == 0o700 else {
            throw AssistantError(
                AssistantError.verifyToolFailed, technical: "private directory has mode \(String(describing: mode))",
                signature: true
            )
        }
    } catch let error as AssistantError {
        try? FileManager.default.removeItem(at: directory)
        throw error
    } catch {
        throw AssistantError(
            AssistantError.verifyToolFailed, technical: "cannot create a private directory: \(error)", signature: true
        )
    }
    return directory
}

func writePrivateFile(_ data: Data, to url: URL) throws {
    guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
        throw AssistantError(
            AssistantError.verifyToolFailed, technical: "cannot write \(url.lastPathComponent)", signature: true
        )
    }
}

// MARK: - הורדה חסומה בגודל

/// הורדת קובץ קטן לזיכרון עם תקרת גודל, אותה רשימת מארחים והפניות כמו שאר המסייע.
final class BoundedDownload: NSObject, URLSessionDataDelegate {
    private let limit: Int
    private var data = Data()
    private var failure: AssistantError?
    private let finished = DispatchSemaphore(value: 0)

    private init(limit: Int) {
        self.limit = limit
    }

    /// חוסם עד סיום ההורדה.
    static func fetch(_ url: URL, limit: Int) throws -> Data {
        guard Endpoints.isAllowed(url) else {
            throw AssistantError(AssistantError.cannotConnect, technical: "invalid URL")
        }
        let download = BoundedDownload(limit: limit)
        let session = URLSession(
            configuration: makeSessionConfiguration(timeout: 30), delegate: download, delegateQueue: nil
        )
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url)
        request.setValue(Endpoints.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        session.dataTask(with: request).resume()
        download.finished.wait()
        if let failure = download.failure { throw failure }
        return download.data
    }

    private func fail(_ error: AssistantError, cancelling task: URLSessionTask) {
        if failure == nil { failure = error }
        task.cancel()
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(Endpoints.isAllowed(request.url) ? request : nil)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let name = dataTask.originalRequest?.url?.lastPathComponent ?? ""
        guard status == 200 else {
            fail(AssistantError(AssistantError.cannotConnect, technical: "\(name): HTTP \(status)"), cancelling: dataTask)
            completionHandler(.cancel)
            return
        }
        if response.expectedContentLength > Int64(limit) {
            fail(AssistantError(
                AssistantError.verifyMalformed, technical: "\(name) is larger than \(limit) bytes", signature: true
            ), cancelling: dataTask)
            completionHandler(.cancel)
            return
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        guard failure == nil else { return }
        guard data.count + chunk.count <= limit else {
            fail(AssistantError(
                AssistantError.verifyMalformed,
                technical: "\(dataTask.originalRequest?.url?.lastPathComponent ?? "") is larger than \(limit) bytes",
                signature: true
            ), cancelling: dataTask)
            return
        }
        data.append(chunk)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if failure == nil, let error = error {
            failure = AssistantError(
                AssistantError.cannotConnect,
                technical: "\(task.originalRequest?.url?.absoluteString ?? ""): \(error.localizedDescription)",
                offline: AssistantError.isOfflineError(error)
            )
        }
        finished.signal()
    }
}
