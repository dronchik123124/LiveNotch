/// What the island does with the sessions of Claude Code and Codex.
public struct AgentSettings: Codable, Equatable, Sendable {
    /// Not shorter than the line that says what has happened.
    public static let idleRange: ClosedRange<Double> = 4...60
    public static let stayRange: ClosedRange<Double> = 1...60
    static let peekDuration = 3.5

    public var isOn = true
    /// Seconds the closed island shows that a session has finished, before it only waits.
    public var idleDuration = 10.0
    /// Minutes it can still be found in the card.
    public var stay = 3.0
    /// The closed island grows for a moment and says what has happened.
    public var peeksRequests = true
    public var peeksResults = true
    public var peeksFailures = true
    public var soundsRequests = false
    /// Off when other people can see the screen.
    public var showsProjects = true
    public var showsPuppies = true
    /// How far the plan of a session is, in the card.
    public var showsStep = true
    /// How much of the five hours and of the week is used up. Claude Code and Codex are asked for it now and then.
    public var showsLimits = true
    /// Who stands for a session of Claude Code, and who for one of Codex.
    public var character = "claude"
    public var codexCharacter = "codex"

    public init() {}

    public func character(for program: AgentProgram) -> String {
        switch program {
        case .claude: character
        case .codex: codexCharacter
        }
    }

    public var peekDuration: Double { Self.peekDuration }

    mutating func clamp() {
        idleDuration = idleDuration.clamped(to: Self.idleRange)
        stay = stay.clamped(to: Self.stayRange)
        // The dog had the old name of the app
        if character == "brovko" { character = "dog" }
    }
}
