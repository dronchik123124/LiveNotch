import Foundation
import LiveNotchCore

/// Asks Claude Code or Codex on this Mac how much of its limits is used up. The program goes online with its own account,
/// Live Notch only reads the numbers.
enum LimitReader {
    private static let patience = 20.0
    /// Another Claude Code may have asked a moment ago, and then its numbers will do.
    private static let freshness = 4 * 60.0
    private static let queue = DispatchQueue(label: "LiveNotch.limits", qos: .utility, attributes: .concurrent)

    /// - Parameter place: an empty folder to run in, so that no project gets involved.
    static func limits(of program: AgentProgram, in place: URL) async -> AgentLimits? {
        await withCheckedContinuation { continuation in
            queue.async {
                let limits = switch program {
                case .claude: claude(in: place)
                case .codex: codex(in: place)
                }
                continuation.resume(returning: limits)
            }
        }
    }

    private static func claude(in place: URL) -> AgentLimits? {
        func read() -> AgentLimits? {
            let file = try? Data(contentsOf: .homeDirectory.appending(path: AgentLimits.claudeFile))
            return file.flatMap { AgentLimits(claude: $0, since: Date.now.timeIntervalSince1970 - freshness) }
        }
        if let limits = read() { return limits }
        guard let command = AgentInstalls.newestClaude(from: AgentLimits.firstClaude) else { return nil }
        guard let run = Run(command, AgentLimits.claudeQuestion, in: place) else { return nil }
        // What it prints is meant for people
        while run.readLine() != nil {}
        run.end()
        return read()
    }

    private static func codex(in place: URL) -> AgentLimits? {
        guard let command = AgentInstalls.codex(), let run = Run(command, AgentLimits.codexArguments, in: place) else { return nil }
        // It is a server and would wait for more questions
        defer { run.end(byForce: true) }
        run.write(AgentLimits.codexQuestion)
        while let line = run.readLine() {
            if AgentLimits.isCodexAnswer(line) { return AgentLimits(codex: line) }
        }
        return nil
    }

    /// A program that is asked something and is not trusted to come to an end by itself.
    private final class Run {
        private let process = Process()
        private let input = Pipe()
        private let output = Pipe()
        private let limit: DispatchWorkItem
        private var rest = Data()

        init?(_ command: URL, _ arguments: [String], in place: URL) {
            process.executableURL = command
            process.arguments = arguments
            process.currentDirectoryURL = place
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // Nothing else of this app is their business. An older command may be a script for the node that lies beside it
            let own = ProcessInfo.processInfo.environment
            process.environment = own.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"].contains($0.key) }.merging([
                "PATH": command.deletingLastPathComponent().path(percentEncoded: false) + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                "DISABLE_AUTOUPDATER": "1",
            ]) { $1 }
            // A program that has ended would take the app along when somebody writes to it
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            limit = DispatchWorkItem { [process] in if process.isRunning { process.terminate() } }
            do { try process.run() } catch {
                Log.agents.error("Cannot ask for the limits: \(error, privacy: .public)")
                return nil
            }
            queue.asyncAfter(deadline: .now() + patience, execute: limit)
        }

        func write(_ data: Data) { try? input.fileHandleForWriting.write(contentsOf: data) }

        /// Nothing after the last one.
        func readLine() -> Data? {
            while true {
                if let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
                    let line = Data(rest[..<end])
                    rest = Data(rest[(end + 1)...])
                    return line
                }
                let more = output.fileHandleForReading.availableData
                if more.isEmpty { return nil }
                rest.append(more)
            }
        }

        func end(byForce isForced: Bool = false) {
            try? input.fileHandleForWriting.close()
            if isForced, process.isRunning { process.terminate() }
            process.waitUntilExit()
            limit.cancel()
        }
    }
}
