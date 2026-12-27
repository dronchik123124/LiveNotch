import LiveNotchCore
import Darwin
import Foundation

// Claude Code and Codex start this for each event of a session. It tells the app what has happened and goes away.
// Whatever goes wrong, it stays silent and ends well: its words would get into the conversation, and its failure would stop the work.

let started = Date().timeIntervalSince1970

// Claude Code sets no limit for background hooks, so a stuck helper would stay forever
signal(SIGALRM) { _ in _exit(0) }
var limit = itimerval(it_interval: timeval(), it_value: timeval(tv_sec: 0, tv_usec: 500_000))
setitimer(ITIMER_REAL, &limit, nil)

let nowhere = open("/dev/null", O_WRONLY)
dup2(nowhere, STDOUT_FILENO)
dup2(nowhere, STDERR_FILENO)

let words = Array(CommandLine.arguments.dropFirst())
let program = words.dropFirst().first.flatMap(AgentProgram.init(rawValue:)) ?? .claude

if let message = AgentMessage(
    input: (try? FileHandle.standardInput.readToEnd()) ?? Data(),
    name: words.first,
    program: program,
    // Claude Code tells its number by itself
    parent: program == .codex ? ProcessTree.starter() : nil,
    environment: ProcessInfo.processInfo.environment,
    folder: FileManager.default.currentDirectoryPath,
    home: NSHomeDirectory(),
    time: started
), let line = try? JSONEncoder().encode(message), line.count < AgentMessage.sizeLimit, let helper = Bundle.main.executableURL {
    // The app keeps its socket one folder above the helper
    AgentSocketPath(folder: helper.resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent())?.send(line)
}
_exit(0)
