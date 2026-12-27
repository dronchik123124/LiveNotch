import LiveNotchCore
import Foundation
import Observation

/// The connections to all the programs. They share one helper, so it may only go when nobody needs it any more.
@MainActor
@Observable
final class AgentConnections {
    let claude: HookConnection
    let codex: HookConnection

    var all: [HookConnection] { [claude, codex] }
    /// There may be something to hear.
    var isListening: Bool { claude.isListening || codex.isListening }

    init(folder: AgentFolder) {
        let helper = HookHelper(folder: folder)
        claude = HookConnection(.claude, folder: folder, helper: helper)
        codex = HookConnection(.codex, folder: folder, helper: helper)
        for connection in all {
            connection.isHelperFree = { [unowned self, unowned connection] in !all.contains { $0 !== connection && $0.isListening } }
        }
        guard isListening else { return }
        do { try helper.install() } catch { Log.agents.error("The helper stays old: \(error, privacy: .public)") }
    }

    func check() { for connection in all { connection.check() } }

    func heard(from program: AgentProgram) { all.first { $0.program == program }?.heard() }
}

/// Connects Live Notch to Claude Code or Codex: shows what will change in its file with hooks, changes it and takes it back.
/// The file is only ever changed after a click of the person.
@MainActor
@Observable
final class HookConnection {
    enum State: Equatable {
        case unknown
        /// There is no folder of the program on this Mac.
        case missing
        case disconnected
        case connected
        /// Connected, but this version of Live Notch or of Claude Code wants other hooks.
        case outdated
        /// The hooks are there, but Codex does not run them until the person has trusted them.
        case untrusted
        case unreadable
    }

    let program: AgentProgram
    private(set) var state = State.unknown
    var isConnected: Bool { state == .connected || state == .outdated || state == .untrusted }
    /// The hooks are there or will be there, but the settings of the program turn all of them off.
    private(set) var areHooksOff = false
    /// The oldest version here, if it is too old: Claude Code does not report Esc then, and Codex reports nothing.
    private(set) var oldVersion: AgentVersion?
    /// What the person has to agree to before anything is written.
    private(set) var preview: String?
    private(set) var hasFailed = false
    /// The helper is in its place and has its hooks here, so there may be something to hear.
    private(set) var isListening = false

    @ObservationIgnored fileprivate var isHelperFree: () -> Bool = { true }
    @ObservationIgnored private let folder: AgentFolder
    /// Where the program keeps its settings.
    @ObservationIgnored private let home: URL
    @ObservationIgnored private let hooks: HookFile
    @ObservationIgnored private let helper: HookHelper
    @ObservationIgnored private var events: [HookEvent] = []
    /// Codex has reported something since it was connected, so its hooks do run.
    @ObservationIgnored private var hasHeard = false

    private static let managed = URL(filePath: "/Library/Application Support/ClaudeCode/managed-settings.json")
    private static let backupLimit = 10
    private static let newFile = Data("{\n}\n".utf8)

    fileprivate init(_ program: AgentProgram, folder: AgentFolder, helper: HookHelper) {
        self.program = program
        self.folder = folder
        self.helper = helper
        home = Self.home(of: program)
        hooks = HookFile(program: program, helper: folder.helperInHome, oldHelper: folder.oldHelperInHome)
        // A file that cannot be read now may have the hooks all the same
        isListening = helper.isInstalled && (try? hooks.connectedEvents(in: read()).isEmpty) != true
    }

    private static func home(of program: AgentProgram) -> URL {
        #if DEBUG
        // A test copy should not come near the real settings
        if let folder = UserDefaults.standard.string(forKey: "\(program.rawValue)Folder") { return URL(filePath: folder) }
        #endif
        return URL.homeDirectory.appending(path: program.folder)
    }

    /// The way to the file, for the person to read.
    var place: String { "~/\(program.folder)/\(program.hookFile)" }

    private var link: URL { home.appending(path: program.hookFile) }
    /// A link is followed, because people keep such files in another folder.
    private var file: URL { link.resolvingSymlinksInPath() }

    func check() {
        let versions = AgentInstalls.versions(of: program)
        switch program {
        case .claude:
            events = HookEvent.supported(by: versions)
            oldVersion = events.contains(.interrupt) ? nil : versions.min()
        case .codex:
            events = HookEvent.codex
            oldVersion = versions.min().flatMap { $0 < AgentProgram.firstCodex ? $0 : nil }
        }
        guard FileManager.default.fileExists(atPath: home.path(percentEncoded: false)) else {
            state = .missing
            return
        }
        do {
            let data = try read()
            let config = program == .codex ? CodexConfig((try? String(contentsOf: home.appending(path: "config.toml"), encoding: .utf8)) ?? "") : nil
            areHooksOff = config?.hasHooksTurnedOff
                ?? [data, try? Data(contentsOf: Self.managed)].compactMap(\.self).contains(where: HookFile.hasHooksTurnedOff)
            state = try state(of: data, config: config)
        } catch {
            state = .unreadable
        }
        if state != .disconnected, state != .outdated { preview = nil }
    }

    private func state(of data: Data, config: CodexConfig?) throws -> State {
        guard try !hooks.connectedEvents(in: data).isEmpty else { return .disconnected }
        guard try hooks.isUpToDate(with: events, in: data) else { return .outdated }
        guard let config, !hasHeard else { return .connected }
        let paths = [link, file].map { $0.path(percentEncoded: false) }
        return try hooks.isTrusted(in: data, at: paths, config: config) ? .connected : .untrusted
    }

    func prepare() {
        check()
        if state == .disconnected || state == .outdated { preview = hooks.preview(of: events) }
    }

    func cancel() { preview = nil }

    fileprivate func heard() {
        guard !hasHeard else { return }
        hasHeard = true
        if state == .untrusted { check() }
    }

    func connect() {
        guard preview != nil else { return }
        attempt {
            try helper.install()
            try change { try hooks.connecting(events, in: $0) }
            isListening = true
            hasHeard = false
        }
    }

    func disconnect() {
        attempt {
            try change { try hooks.disconnecting($0) }
            isListening = false
            if isHelperFree() { helper.remove() }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            hasFailed = false
        } catch {
            hasFailed = true
            Log.agents.error("The hooks of \(self.program.name, privacy: .public) stay as they were: \(error, privacy: .public)")
        }
        preview = nil
        check()
    }

    private func read() throws -> Data {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return Self.newFile }
        return try Data(contentsOf: file)
    }

    private func change(_ edit: (Data) throws -> Data) throws {
        // The program writes into the same file, and its change should not get lost
        for _ in 0..<3 {
            let old = try read()
            let new = try edit(old)
            guard new != old else { return }
            let exists = FileManager.default.fileExists(atPath: file.path(percentEncoded: false))
            if exists { try backUp(old) }
            let fresh = file.deletingLastPathComponent().appending(path: ".\(program.hookFile).livenotch")
            // When all goes well, it has another name by then
            defer { try? FileManager.default.removeItem(at: fresh) }
            try create(fresh, with: new)
            if exists, let mode = try FileManager.default.attributesOfItem(atPath: file.path(percentEncoded: false))[.posixPermissions] {
                try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: fresh.path(percentEncoded: false))
            }
            guard try read() == old else { continue }
            guard rename(fresh.path(percentEncoded: false), file.path(percentEncoded: false)) == 0 else { throw POSIXError(.EIO) }
            return
        }
        throw CocoaError(.fileWriteUnknown)
    }

    /// Only this user can read it from the first moment on, and `Data.write` does not promise that.
    private func create(_ file: URL, with data: Data) throws {
        // One may be left from a crash
        try? FileManager.default.removeItem(at: file)
        let descriptor = open(file.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.close()
    }

    /// The settings may hold keys, so only this user can read the copies.
    private func backUp(_ data: Data) throws {
        try folder.prepare()
        let time = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)
        ))
        // "settings-..." for Claude Code and "hooks-..." for Codex
        let prefix = program.hookFile.replacingOccurrences(of: ".json", with: "-")
        let copy = folder.backups.appending(path: "\(prefix)\(time).json")
        try data.write(to: copy, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: copy.path(percentEncoded: false))
        let copies = try FileManager.default.contentsOfDirectory(at: folder.backups, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for old in copies.dropLast(Self.backupLimit) { try? FileManager.default.removeItem(at: old) }
    }
}
