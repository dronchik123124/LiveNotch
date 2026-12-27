/// A program whose sessions Live Notch can follow.
public enum AgentProgram: String, CaseIterable, Codable, Sendable {
    case claude
    case codex

    /// The way people know it. It is never translated.
    public var name: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// For the places where every letter counts.
    public var shortName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }

    /// The place of its hooks, counted from the home folder.
    public var folder: String {
        switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        }
    }

    public var hookFile: String {
        switch self {
        case .claude: "settings.json"
        case .codex: "hooks.json"
        }
    }

    /// Codex skips background hooks before this version and warns about them in every session.
    public static let firstCodex = AgentVersion(0, 148, 0)
}
