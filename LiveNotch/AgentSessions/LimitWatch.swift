import Foundation
import LiveNotchCore

/// Keeps the limits fresh while sessions work, and leaves the programs alone when nothing happens.
@MainActor
final class LimitWatch {
    /// The servers of both programs do not like to be asked more often.
    static let pause = 5 * 60.0
    /// At the end of a turn and in the settings somebody may look at the numbers.
    static let shortPause = 60.0

    var answered: (AgentProgram, AgentLimits?) -> Void = { _, _ in }

    private let place: URL
    private var asked: [AgentProgram: Date] = [:]
    private var waiting: Set<AgentProgram> = []

    init(place: URL) { self.place = place }

    func ask(_ program: AgentProgram, after pause: Double = pause) {
        if let last = asked[program], Date.now.timeIntervalSince(last) < pause { return }
        guard waiting.insert(program).inserted else { return }
        asked[program] = .now
        Task { [weak self, place] in
            let limits = await LimitReader.limits(of: program, in: place)
            guard let self else { return }
            waiting.remove(program)
            answered(program, limits)
        }
    }
}
