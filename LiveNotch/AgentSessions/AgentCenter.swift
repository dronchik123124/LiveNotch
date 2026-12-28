import AppKit
import LiveNotchCore
import Observation

/// Connects the sessions and the island: hears the helper, decides what to show and when to call the person.
@MainActor
final class AgentCenter {
    let model = AgentModel()
    let connections: AgentConnections
    /// Off while something covers the island or the Mac is locked.
    var isInSight = true {
        didSet { if isInSight != oldValue { check() } }
    }

    private let folder = AgentFolder()
    private let settings: AppSettings
    private let send: (IslandEvent) -> Void
    /// Whether a Focus asks for silence.
    private let isQuiet: () -> Bool
    private let socket: AgentSocket
    private let processes = ProcessWatch()
    private let touches = TouchWatch()
    private let limits: LimitWatch

    private var sessions = AgentSessions()
    private var hasSessions = false
    private var pace = AgentPace()
    private var update: ObservedUpdate<Wanted>?
    private var nextCheck: Task<Void, Never>?
    private var approvalCheck: Task<Void, Never>?
    /// The ones whose limits are asked for.
    private var programs: Set<AgentProgram> = []
    /// Looked up once for each process, the way to the window does not change.
    private var owners: [Int32: URL] = [:]

    private struct Wanted: Equatable {
        var isOn: Bool
        /// The programs that report to Live Notch.
        var programs: Set<AgentProgram>
        var agents: AgentSettings
    }

    init(settings: AppSettings, isQuiet: @escaping () -> Bool, send: @escaping (IslandEvent) -> Void) {
        self.settings = settings
        self.isQuiet = isQuiet
        self.send = send
        connections = AgentConnections(folder: folder)
        limits = LimitWatch(place: folder.url)
        socket = AgentSocket(folder: folder.url)
        socket.received = { [unowned self] in receive($0) }
        processes.ended = { [unowned self] in report(sessions.processEnded($0, at: time)) }
        touches.touched = { [unowned self] in check() }
        model.characters = SpriteSheet.all(added: folder.url.appending(path: "Characters"))
        limits.answered = { [unowned self] in learn($1, of: $0) }
        model.askForLimits = { [unowned self] in askForLimits(after: LimitWatch.shortPause) }
        model.recall = { [unowned self] in recall() }
        model.focus = { [unowned self] in focus($0) }
    }

    func start() {
        update = ObservedUpdate { [settings, connections] in
            Wanted(
                isOn: settings.preferences.agents.isOn && connections.isListening,
                programs: Set(connections.all.filter(\.isListening).map(\.program)), agents: settings.preferences.agents
            )
        } apply: { [unowned self] in follow($0) }
    }

    func stop() {
        socket.stop()
        approvalCheck?.cancel()
        approvalCheck = nil
    }

    private func follow(_ wanted: Wanted) {
        if model.settings != wanted.agents { model.settings = wanted.agents }
        sessions.idleDuration = wanted.agents.idleDuration
        sessions.stay = wanted.agents.stay * 60
        if wanted.isOn {
            socket.start()
            check()
        } else {
            socket.stop()
            report(sessions.clear())
        }
        programs = wanted.isOn && wanted.agents.showsLimits ? wanted.programs : []
        model.limits = model.limits.filter { programs.contains($0.key) }
        model.silent.formIntersection(programs)
        send(.agentLimits(model.limited.count))
        askForLimits()
    }

    private func askForLimits(after pause: Double = LimitWatch.pause) {
        for program in programs { limits.ask(program, after: pause) }
    }

    /// Without an answer the last numbers stay. They have times of their own.
    private func learn(_ answer: AgentLimits?, of program: AgentProgram) {
        guard programs.contains(program) else { return }
        if let answer {
            model.limits[program] = answer
            model.silent.remove(program)
        } else if model.limits[program] == nil {
            model.silent.insert(program)
        }
        send(.agentLimits(model.limited.count))
    }

    /// The same clock as in the helper, which runs apart.
    private var time: Double { Date.now.timeIntervalSince1970 }

    private func receive(_ message: AgentMessage) {
        // It may have been on its way when the person turned everything off
        guard settings.preferences.agents.isOn else { return }
        connections.heard(from: message.program)
        if programs.contains(message.program) {
            limits.ask(message.program, after: message.event == .stop || message.event == .stopFailure ? LimitWatch.shortPause : LimitWatch.pause)
        }
        lookForPerson()
        report(sessions.receive(message, at: time))
    }

    /// After a swipe that asks to see the sessions again.
    func recall() {
        lookForPerson()
        report(sessions.recall(at: time))
    }

    private func check() {
        lookForPerson()
        report(sessions.check(at: time))
    }

    private func lookForPerson() {
        sessions.isInSight = isInSight
        sessions.lastTouch = time - touches.secondsSinceLast
    }

    private func display(_ rows: [AgentSession]) {
        let previous = model.sessions.count
        model.follow(rows)
        if previous != model.sessions.count { send(.agentRows(model.sessions.count)) }
    }

    /// The content comes first, so the island never opens around an old picture.
    private func report(_ events: [AgentSessions.Event]) {
        let shown = sessions.sessions
        findOwners(of: shown)
        display(pace.follow(shown, at: time))
        processes.follow(sessions.processes)
        // A turn can answer the question and report its result in the same event.
        if events.contains(.answered) { send(.attentionResolved) }
        for event in events {
            switch event {
            case .appeared: send(.activityStarted(.agentSessions))
            case .vanished: send(.activityEnded(.agentSessions))
            case .started: send(.activityChanged(.agentSessions))
            case .asked(let session):
                send(.attentionRequested)
                if model.settings.soundsRequests, !settings.isPaused, !isQuiet() { AgentSound.play() }
                if model.settings.peeksRequests { tell(session) }
            case .answered: break
            case .finished(let session):
                send(.activityChanged(.agentSessions))
                if model.settings.peeksResults { tell(session) }
            case .failed(let session):
                send(.activityChanged(.agentSessions))
                if model.settings.peeksFailures { tell(session) }
            }
        }
        // After the island has been told, so that it can tell a new chat from the next turn of an old one
        if hasSessions == shown.isEmpty {
            hasSessions.toggle()
            send(.contentChanged(.agentSessions, isThere: hasSessions))
        }
        touches.listen(sessions.awaitsTouch)
        planCheck()
        watchApprovals()
    }

    private func watchApprovals() {
        guard connections.codex.isListening, !sessions.codexProcesses.isEmpty else {
            approvalCheck?.cancel()
            approvalCheck = nil
            return
        }
        guard approvalCheck == nil else { return }
        let folder = connections.codex.home
        approvalCheck = Task { [weak self] in
            while (try? await Task.sleep(for: .milliseconds(300))) != nil, let self {
                let processes = sessions.codexProcesses
                let signals = await Task.detached(priority: .utility) {
                    CodexSignal.recent(in: folder, processes: processes, at: Date.now.timeIntervalSince1970)
                }.value
                guard !Task.isCancelled else { return }
                let previous = sessions
                let events = sessions.receive(signals, at: time)
                if sessions != previous { report(events) }
            }
        }
    }

    private func tell(_ session: AgentSession) {
        guard !isQuiet() else { return }
        model.news = session
        send(.overlay(.peek(.agentSessions), seconds: model.settings.peekDuration))
    }

    private func planCheck() {
        nextCheck?.cancel()
        guard let moment = [sessions.nextCheck, pace.nextCheck].compactMap(\.self).min() else { return }
        nextCheck = Task { [weak self] in
            guard let wait = self.map({ max(0, moment - $0.time) }) else { return }
            guard (try? await Task.sleep(for: .seconds(wait))) != nil, !Task.isCancelled else { return }
            self?.check()
        }
    }

    private func findOwners(of shown: [AgentSession]) {
        let running = sessions.processes
        owners = owners.filter { running.contains($0.key) }
        for session in shown {
            guard let process = session.process, owners[process] == nil, let app = SessionOwner.app(of: session) else { continue }
            owners[process] = app
        }
        let reachable = Set(shown.filter { $0.process.map { owners[$0] != nil } == true }.map(\.id))
        if model.reachable != reachable { model.reachable = reachable }
    }

    #if DEBUG
    func pretend(absence: Double?) {
        touches.absence = absence
        if absence == 0 { check() }
    }
    #endif

    private func focus(_ session: AgentSession) {
        guard let app = session.process.flatMap({ owners[$0] }) else { return }
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

@MainActor
enum AgentSound {
    private static let sound = NSSound(named: "Ping")

    static func play() {
        sound?.stop()
        sound?.play()
    }
}
