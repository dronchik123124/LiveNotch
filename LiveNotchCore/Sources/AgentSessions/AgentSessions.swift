/// All the sessions on this Mac. Decides which one matters most, when to call the person
/// and when a silent one is not worth the space around the camera any more.
/// A result goes away soon after the person could see it, so it matters whether there is anybody to see it.
public struct AgentSessions: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        /// There is something to show in the island.
        case appeared
        case vanished
        case asked(AgentSession)
        /// Nobody waits for the person any more.
        case answered
        /// Comes again when the person was not there the first time. So does `failed`.
        case finished(AgentSession)
        case failed(AgentSession)
        /// Worth a place in the island again if it was swiped away.
        case started

        func isResult(of session: String) -> Bool {
            switch self {
            case .finished(let one), .failed(let one): one.id == session
            default: false
            }
        }
    }

    /// After the result the session waits for the person, then it falls asleep, and then the island hides.
    static let waiting = 30.0
    static let sleeping = 30.0
    /// An error is not over so soon.
    static let errorLife = 4 * 60.0
    /// A build may be silent for long, but on old versions so is a turn that was stopped with Esc.
    static let longWork = 20 * 60.0
    static let helperLife = 15 * 60.0
    /// Without the number of its process nobody can say whether a silent session is still there.
    static let unknownLife = 30 * 60.0
    /// Who does not touch the Mac for so long is not there. Reading and dictating take less.
    static let absence = 2 * 60.0

    /// How long the closed island shows a result as one, and how long the card shows the session.
    public var idleDuration = AgentSettings().idleDuration
    public var stay = AgentSettings().stay * 60
    /// When the person last touched the Mac. Set it before each event and check. Without it they are always there.
    public var lastTouch: Double?
    /// Off while something covers the island or the Mac is locked.
    public var isInSight = true
    public private(set) var isShown = false
    private var all: [AgentSession] = []
    private var isAway = false
    /// The last touch while the island was in sight. What came after it may not have been seen.
    private var lastLook = -Double.infinity

    public init() {}

    /// The ones to show, the most important first. Equal ones keep their order through the whole turn.
    public var sessions: [AgentSession] {
        all.filter { !$0.isForgotten }.sorted { one, other in
            let first = (one.rank, -(one.turnStarted ?? one.since), one.id)
            let second = (other.rank, -(other.turnStarted ?? other.since), other.id)
            return first < second
        }
    }

    public var processes: Set<Int32> { Set(all.compactMap(\.process)) }

    /// The next touch would mean that somebody has seen a result, or has come back to it.
    public var awaitsTouch: Bool { isInSight && all.contains(where: isUnseen) }

    public mutating func receive(_ message: AgentMessage, at time: Double) -> [Event] {
        // What the person has missed in this session is old now
        var events = check(at: time).filter { !$0.isResult(of: message.session) }
        let wasAsking = isAsking
        let index: Int
        if let known = all.firstIndex(where: { $0.id == message.session }) {
            index = known
        } else {
            guard Self.canBegin(with: message) else { return events }
            // One process of Claude Code has one session at a time. Codex keeps all of them in one
            if message.program == .claude, let process = message.process { all.removeAll { $0.process == process } }
            all.append(AgentSession(message, at: time))
            index = all.count - 1
        }
        let requests = all[index].requests
        let wasFailed = all[index].activity == .failed
        let wasInBackground = all[index].activity == .background
        let wasDone = all[index].activity == .done && !all[index].isCardOnly
        all[index].follow(message, at: time)
        let session = all[index]

        events += refresh()
        switch message.event {
        case .userPromptSubmit: events.append(.started)
        case .stop where session.activity == .done && !wasDone: events.append(.finished(session))
        // Nobody has typed anything for a minute, and no agent works
        case .notification where session.activity == .done && wasInBackground: events.append(.finished(session))
        case .stopFailure where session.activity == .failed && !wasFailed: events.append(.failed(session))
        default: break
        }
        if session.requests.contains(where: { $0.isVisible && !requests.contains($0) }) { events.append(.asked(session)) }
        if wasAsking, !isAsking { events.append(.answered) }
        return events
    }

    public mutating func processEnded(_ process: Int32, at time: Double) -> [Event] {
        let wasAsking = isAsking
        for index in all.indices where all[index].process == process {
            all[index].leave(at: time)
            // Nothing is left to follow, and the number may go to somebody else
            all[index].process = nil
        }
        return refresh() + (wasAsking && !isAsking ? [.answered] : [])
    }

    /// When to call `check` next.
    public var nextCheck: Double? { all.flatMap(deadlines).min() }

    public mutating func check(at time: Double) -> [Event] {
        let wasAsking = isAsking
        all.removeAll { session in Self.end(of: session).map { time >= $0 } ?? false }
        let missed = lookForPerson(at: time)
        var failed: [String] = []
        var rested: [String] = []
        for index in all.indices {
            if let moment = all[index].failsAt, time >= moment {
                all[index].giveUp(at: time)
                failed.append(all[index].id)
            }
            if let moment = all[index].restsAt, time >= moment {
                all[index].rest(at: time)
                rested.append(all[index].id)
            }
            all[index].helpers = all[index].helpers.filter { time < $0.value + Self.helperLife }
            if let settled = settledStart(of: all[index]), time >= settled { all[index].base = .idle }
            if let napStart = napStart(of: all[index]), time >= napStart {
                all[index].isAsleep = true
                all[index].since = time
            }
            if let end = islandEnd(of: all[index]), time >= end { all[index].isCardOnly = true }
            if let end = stayEnd(of: all[index]), time >= end { all[index].isForgotten = true }
        }
        let failures = all.filter { failed.contains($0.id) }.map(Event.failed) + all.filter { rested.contains($0.id) }.map(Event.finished)
        return refresh() + (missed.map { [$0] } ?? []) + failures + (wasAsking && !isAsking ? [.answered] : [])
    }

    /// Puts what only the card still shows back into the closed island.
    public mutating func recall(at time: Double) -> [Event] {
        let events = check(at: time)
        for index in all.indices where all[index].isCardOnly {
            all[index].isCardOnly = false
            all[index].isRecalled = true
        }
        return events + refresh()
    }

    public mutating func clear() -> [Event] {
        let wasAsking = isAsking
        all = []
        return refresh() + (wasAsking ? [.answered] : [])
    }

    /// From a result until the closed island hides.
    var farewell: Double { idleDuration + Self.waiting + Self.sleeping }

    /// The goodbye of a session that nobody has seen is no news. Of Codex many words may still come after a turn,
    /// and only these mean that something goes on.
    private static func canBegin(with message: AgentMessage) -> Bool {
        switch (message.program, message.event) {
        case (_, .sessionEnd): false
        case (.claude, _), (.codex, .userPromptSubmit), (.codex, .preToolUse), (.codex, .permissionRequest), (.codex, .subagentStart), (.codex, .stop): true
        case (.codex, _): false
        }
    }

    private var isAsking: Bool { all.contains { $0.activity == .asking } }

    /// What came while nobody was there begins anew for the one who is back.
    /// - Returns: the most important of it. The island has room for one line, the card has the others.
    private mutating func lookForPerson(at time: Double) -> Event? {
        let isThere = isInSight && (lastTouch.map { time - $0 < Self.absence } ?? true)
        let missed = isAway && isThere ? sessions.filter(isUnseen).map(\.id) : []
        for index in all.indices where missed.contains(all[index].id) { all[index].tellAgain(at: time) }
        isAway = !isThere
        if isInSight { lastLook = lastTouch ?? time }
        guard let first = all.first(where: { $0.id == missed.first }) else { return nil }
        return first.activity == .failed ? .failed(first) : .finished(first)
    }

    /// While nobody is there, such a result does not grow old. All its times run from the moment when it was told to somebody.
    private func isUnseen(_ session: AgentSession) -> Bool {
        session.resultAt != nil && !session.isBusy && session.activity != .leaving && session.toldAt > lastLook
    }

    private mutating func refresh() -> [Event] {
        let shouldShow = all.contains { !$0.isForgotten && !$0.isCardOnly }
        guard shouldShow != isShown else { return [] }
        isShown = shouldShow
        return [shouldShow ? .appeared : .vanished]
    }

    private func deadlines(of session: AgentSession) -> [Double] {
        var moments = [
            Self.end(of: session), session.failsAt, session.restsAt, settledStart(of: session), napStart(of: session), islandEnd(of: session), stayEnd(of: session),
        ].compactMap(\.self)
        // Then it will be clear whether anybody is there
        if isUnseen(session), !isAway, let lastTouch { moments.append(lastTouch + Self.absence) }
        return moments + session.helpers.values.map { $0 + Self.helperLife }
    }

    /// Without a process nobody will tell that the session is over.
    private static func end(of session: AgentSession) -> Double? {
        session.endsAt ?? (session.process == nil ? session.heard + unknownLife : nil)
    }

    private func settledStart(of session: AgentSession) -> Double? {
        session.activity == .done && !(isAway && isUnseen(session)) ? session.toldAt + idleDuration : nil
    }

    private func napStart(of session: AgentSession) -> Double? {
        switch session.activity {
        case .asking, .leaving, .asleep: nil
        case .thinking, .working, .background: session.heard + Self.longWork
        case .done where isAway && isUnseen(session), .failed where isAway && isUnseen(session): nil
        case .failed: max(session.heard, session.toldAt) + Self.errorLife
        default: max(session.heard, session.toldAt) + idleDuration + Self.waiting
        }
    }

    /// When the closed island has shown it long enough. An error stays there as long as the card shows it as one.
    private func islandEnd(of session: AgentSession) -> Double? {
        switch session.activity {
        case _ where session.isCardOnly || session.isForgotten || session.isRecalled: nil
        case .asking, .leaving, .thinking, .working, .background, .failed: nil
        // Nothing has happened in it, so there is nothing to tell for long
        case .ready, .stopped: session.toldAt + idleDuration
        case .done where isAway && isUnseen(session): nil
        default: session.toldAt + farewell
        }
    }

    private func stayEnd(of session: AgentSession) -> Double? {
        let start = max(session.heard, session.toldAt)
        return switch session.activity {
        case _ where session.isForgotten || isUnseen(session): nil
        case .asking, .leaving, .thinking, .working, .background: nil
        // The last thing it did may have taken longer than the whole stay
        case .asleep: max(start + stay, session.since + Self.sleeping)
        case .failed: start + max(stay, Self.errorLife + Self.sleeping)
        default: start + max(stay, farewell)
        }
    }
}

extension AgentSessions {
    /// Only while a permission check or a Computer Use call is in flight.
    public var codexProcesses: Set<Int32> {
        Set(all.compactMap { session in
            !session.isAsleep && session.requests.contains { $0.approval != nil } ? session.process : nil
        })
    }

    /// Status changes are per process. Prefer the matching permission hook to a tool
    /// that has been running for a while, and never use one change for two sessions.
    public mutating func receive(_ signals: [CodexSignal], at time: Double) -> [Event] {
        let wasAsking = isAsking
        let before = all.map { $0.requests.filter(\.isVisible) }
        for signal in signals {
            var best: (session: Int, request: Int)?
            var score = (-1, -Double.infinity)
            for i in all.indices where all[i].process == signal.process && !all[i].isAsleep {
                for j in all[i].requests.indices {
                    let request = all[i].requests[j]
                    guard let approval = request.approval, signal.time > approval.lastSignal,
                          signal.time >= request.time - CodexApproval.lead else { continue }
                    all[i].requests[j].approval?.lastSignal = signal.time
                    guard approval.isWaiting == (signal.kind == .resolved) else { continue }
                    if signal.kind == .automatic && !approval.hasHook { continue }
                    let priority = (approval.hasHook ? 1 : 0, -abs(signal.time - request.time))
                    if priority > score {
                        best = (i, j)
                        score = priority
                    }
                }
            }
            guard let (i, j) = best else { continue }
            if signal.kind == .waiting {
                all[i].requests[j].approval?.isWaiting = true
            } else if CodexApproval.isComputerUse(all[i].requests[j].tool) {
                all[i].requests[j].approval?.isWaiting = false
                all[i].requests[j].approval?.hasHook = false
            } else {
                all[i].requests.remove(at: j)
            }
        }
        var events: [Event] = []
        for i in all.indices {
            // Older versions without diagnostics can still report an explicit permission.
            for j in all[i].requests.indices {
                let request = all[i].requests[j]
                if let approval = request.approval, approval.hasHook, !approval.isWaiting, time - request.time >= CodexApproval.patience {
                    all[i].requests[j].approval = nil
                }
            }
            let visible = all[i].requests.filter(\.isVisible)
            if visible.isEmpty != before[i].isEmpty { all[i].since = time }
            if visible.contains(where: { request in !before[i].contains { $0.time == request.time } }) {
                all[i].isCardOnly = false
                all[i].isAsleep = false
                events.append(.asked(all[i]))
            }
        }
        if wasAsking, !isAsking { events.append(.answered) }
        return refresh() + events
    }
}
