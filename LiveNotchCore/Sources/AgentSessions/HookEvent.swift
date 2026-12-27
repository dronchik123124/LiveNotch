/// The moments of a session that Live Notch asks to hear about.
public enum HookEvent: String, CaseIterable, Codable, Sendable {
    case sessionStart = "SessionStart"
    case userPromptSubmit = "UserPromptSubmit"
    case preToolUse = "PreToolUse"
    /// Nothing is reported when the person allows a tool. The end of that tool is the first sign of it.
    case postToolUse = "PostToolUse"
    case postToolUseFailure = "PostToolUseFailure"
    case permissionRequest = "PermissionRequest"
    case notification = "Notification"
    case subagentStart = "SubagentStart"
    case subagentStop = "SubagentStop"
    case stop = "Stop"
    case stopFailure = "StopFailure"
    case interrupt = "Interrupt"
    case sessionEnd = "SessionEnd"
    /// Only Codex reports these two. It has no word for a turn that ended with an error, but it tells how each request
    /// to the model went and when it tries once more.
    case preModelRequest = "PreModelRequest"
    case postModelRequest = "PostModelRequest"

    /// An older version meets every session with a warning about an event it does not know.
    public var since: AgentVersion? { self == .interrupt ? AgentVersion(2, 1, 335) : nil }

    /// Claude Code and Codex ignore this for an interrupt and may kill a background hook together with the session.
    public var runsInBackground: Bool { self != .interrupt && self != .sessionEnd }

    /// Codex reports the start of a session together with its first prompt, and the two overtake each other.
    /// The prompt says enough. The versions of Codex pass over the events they do not know in silence.
    public static let codex: [HookEvent] = [
        .userPromptSubmit, .preToolUse, .postToolUse, .permissionRequest, .subagentStart, .subagentStop, .stop, .interrupt, .sessionEnd,
        .preModelRequest, .postModelRequest,
    ]

    static let claude = allCases.filter { $0 != .preModelRequest && $0 != .postModelRequest }

    /// The events of Claude Code that every one of these versions knows. Nobody knows what an unknown version can do.
    public static func supported(by versions: [AgentVersion]) -> [HookEvent] {
        claude.filter { event in
            guard let since = event.since else { return true }
            return versions.min().map { $0 >= since } ?? false
        }
    }
}
