import Foundation
import LiveNotchCore
import Security

/// Gets a new version and puts it in the place of the running one.
///
/// Anybody could put a file on a server. So the new app has to be signed with the same certificate as this one,
/// and the certificate never leaves the Mac of the author.
struct UpdateInstaller {
    enum Trouble: Error {
        case noImage
        case notMounted
        case anotherVersion
        case notOurs(OSStatus)
    }

    private static let sizeLimit: Int64 = 200_000_000

    let app = Bundle.main.bundleURL

    /// A copy that somebody has built without a certificate cannot tell its successor from a stranger. And macOS runs an app
    /// from a place of its own, which nobody can write to, until it has been moved out of the downloads.
    var canInstall: Bool {
        Self.requirement != nil && !app.path(percentEncoded: false).contains("/AppTranslocation/")
            && FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false))
    }

    func install(_ version: AppVersion, from image: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        // On the same disk as the app, so that the exchange at the end is a single step
        let place = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: place) }
        let file = place.appending(path: "LiveNotch.dmg")
        try await Self.download(image, to: file, progress: progress)

        let volume = place.appending(path: "volume")
        try files.createDirectory(at: volume, withIntermediateDirectories: false)
        let fresh = place.appending(path: app.lastPathComponent)
        guard try await Self.run("/usr/bin/hdiutil", "attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", volume.path(percentEncoded: false), file.path(percentEncoded: false)) else {
            throw Trouble.notMounted
        }
        let copied = Result { try files.copyItem(at: volume.appending(path: "Live Notch.app"), to: fresh) }
        _ = try? await Self.run("/usr/bin/hdiutil", "detach", "-force", volume.path(percentEncoded: false))
        try copied.get()

        // The copy is checked and not the image, because nobody else can change it any more
        try Self.check(fresh)
        let info = NSDictionary(contentsOf: fresh.appending(path: "Contents/Info.plist"))
        guard (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init) == version else { throw Trouble.anotherVersion }
        // Otherwise the new app would take over the mark of a download from the old one
        _ = try files.replaceItemAt(app, withItemAt: fresh, options: .usingNewMetadataOnly)
    }

    /// Waits in a shell until this app has ended, and opens what lies in its place then.
    func relaunchAfterExit() throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [
            "-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open \"$1\"", "\(getpid())", app.path(percentEncoded: false),
        ]
        try process.run()
    }

    /// What this app itself is signed with. Nothing if that is only a hash of this very build.
    private static let requirement: String? = {
        var code: SecCode?
        var file: SecStaticCode?
        var requirement: SecRequirement?
        var text: CFString?
        guard
            SecCodeCopySelf([], &code) == errSecSuccess, let code,
            SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
            SecCodeCopyDesignatedRequirement(file, [], &requirement) == errSecSuccess, let requirement,
            SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text = text as String?,
            text.contains("certificate")
        else { return nil }
        return text
    }()

    private static func check(_ app: URL) throws {
        var code: SecStaticCode?
        let opened = SecStaticCodeCreateWithPath(app as CFURL, [], &code)
        var ours: SecRequirement?
        guard
            opened == errSecSuccess, let code, let requirement,
            SecRequirementCreateWithString(requirement as CFString, [], &ours) == errSecSuccess, let ours
        else { throw Trouble.notOurs(opened) }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let answer = SecStaticCodeCheckValidity(code, flags, ours)
        guard answer == errSecSuccess else { throw Trouble.notOurs(answer) }
    }

    private static func download(_ image: URL, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "LiveNotch", "Accept-Language": "en"]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (loaded, response) = try await session.download(from: image, delegate: DownloadWatch(limit: sizeLimit, progress: progress))
        guard image.isFileURL || (response as? HTTPURLResponse)?.statusCode == 200 else {
            try? FileManager.default.removeItem(at: loaded)
            throw Trouble.noImage
        }
        try FileManager.default.moveItem(at: loaded, to: file)
    }

    private static func run(_ program: String, _ arguments: String...) async throws -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: program)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }
}

private final class DownloadWatch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let limit: Int64
    private let progress: @Sendable (Double) -> Void
    private var watch: NSKeyValueObservation?

    init(limit: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.limit = limit
        self.progress = progress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        watch = task.progress.observe(\.fractionCompleted) { [weak task, limit, progress] now, _ in
            if let task, task.countOfBytesReceived > limit { task.cancel() }
            progress(now.fractionCompleted)
        }
    }
}
