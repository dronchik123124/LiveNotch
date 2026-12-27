import LiveNotchCore
import Foundation
import Observation

/// What the island shows about the sessions. All screens share it.
@MainActor
@Observable
final class AgentModel {
    /// The most important one comes first.
    private(set) var sessions: [AgentSession] = []
    /// The one beside the camera. The last of them stays while the island closes over it.
    private(set) var front: AgentSession?
    /// The session that a peek tells about. It may not be the most important one.
    var news: AgentSession?
    var settings = AgentSettings()
    var characters: [SpriteSheet] = []
    /// The sessions whose window can be brought forward.
    var reachable: Set<String> = []

    /// What the programs have told about their limits.
    var limits: [AgentProgram: AgentLimits] = [:]
    /// The ones that were asked and did not tell anything.
    var silent: Set<AgentProgram> = []

    @ObservationIgnored var askForLimits: () -> Void = {}
    @ObservationIgnored var recall: () -> Void = {}
    @ObservationIgnored var focus: (AgentSession) -> Void = { _ in }

    var lead: AgentSession? { sessions.first }
    /// Whether the rows have to say which program each session belongs to.
    var isMixed: Bool { Set(sessions.map(\.program)).count > 1 }

    /// The programs with limits to show, always in the same order.
    var limited: [AgentProgram] { settings.showsLimits ? AgentProgram.allCases.filter { limits[$0] != nil } : [] }

    func character(for program: AgentProgram) -> SpriteSheet? {
        characters.first { $0.id == settings.character(for: program) } ?? characters.first
    }

    /// The card keeps its last sessions while it closes too.
    func follow(_ sessions: [AgentSession]) {
        if !sessions.isEmpty, sessions != self.sessions { self.sessions = sessions }
        if let front = sessions.first(where: { !$0.isCardOnly }), front != self.front { self.front = front }
    }
}
