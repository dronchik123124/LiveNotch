import Testing
@testable import LiveNotchCore

struct CodexSessionTests {
    var sessions = AgentSessions()
    var now = 1000.0

    @discardableResult
    mutating func send(
        _ event: HookEvent, _ tool: String? = nil, session: String = "a", id: String = "t", agent: String? = nil, turn: String? = nil,
        request: AgentRequest? = nil, after seconds: Double = 2
    ) -> [AgentSessions.Event] {
        let early = wait(seconds)
        var message = AgentMessage(event, session: session, time: now)
        message.program = .codex
        message.project = "Shop"
        // All of them live in one process
        message.process = 1
        message.tool = tool
        message.toolUse = tool.flatMap { _ in event == .permissionRequest ? nil : id }
        message.agent = agent
        message.agentType = agent.map { _ in "default" }
        message.turn = turn
        message.request = request
        return early + sessions.receive(message, at: now)
    }

    @discardableResult
    mutating func wait(_ seconds: Double) -> [AgentSessions.Event] {
        let end = now + seconds
        var events: [AgentSessions.Event] = []
        while let next = sessions.nextCheck, next <= end {
            now = max(now, next)
            events += sessions.check(at: now)
        }
        now = end
        return events
    }

    var lead: AgentSession? { sessions.sessions.first }

    private static let computer = "mcp__cua_repl__js"

    @discardableResult
    mutating func signal(_ kind: CodexSignal.Kind, process: Int32 = 1) -> [AgentSessions.Event] {
        sessions.receive([CodexSignal(process: process, kind: kind, time: now)], at: now + 0.3)
    }

    @Test mutating func automaticReviewDoesNotCallThePersonEvenForALongCommand() {
        send(.userPromptSubmit)
        send(.preToolUse, "Bash")
        #expect(send(.permissionRequest, "Bash", after: 0.01).isEmpty)
        #expect(lead?.activity == .working(.run))
        #expect(signal(.automatic).isEmpty)
        #expect(sessions.codexProcesses.isEmpty)
        #expect(wait(30).isEmpty)
        #expect(lead?.activity == .working(.run))
        #expect(send(.postToolUse, "Bash").isEmpty)
    }

    @Test mutating func anAnswerClearsTheRequestWhileTheCommandStillRuns() {
        send(.preToolUse, "Bash")
        send(.permissionRequest, "Bash")
        #expect(signal(.waiting, process: 2).isEmpty)
        #expect(signal(.waiting).count == 1)
        #expect(lead?.activity == .asking)
        #expect(signal(.waiting).isEmpty)
        wait(1)
        #expect(signal(.resolved) == [.answered])
        #expect(lead?.activity == .working(.run))
        #expect(sessions.codexProcesses.isEmpty)
    }

    @Test mutating func computerUseCanAskTwiceInsideOneCallWithoutAPermissionHook() {
        send(.preToolUse, Self.computer, id: "one")
        #expect(lead?.activity == .working(.other))
        #expect(sessions.codexProcesses == [1])
        for _ in 0..<2 {
            wait(3)
            guard case .asked(let session) = signal(.waiting).first else { return #expect(Bool(false)) }
            #expect(session.tool == Self.computer)
            send(.preToolUse, "Bash", id: "two")
            send(.postToolUse, "Bash", id: "two")
            #expect(lead?.activity == .asking)
            #expect(signal(.resolved) == [.answered])
            #expect(lead?.activity == .working(.other))
        }
        send(.postToolUse, Self.computer, id: "one")
        #expect(sessions.codexProcesses.isEmpty)
        #expect(signal(.waiting).isEmpty)
    }

    @Test mutating func aSlowComputerUseCallAloneIsNeverAPermissionRequest() {
        send(.preToolUse, Self.computer)
        wait(25)
        #expect(sessions.receive([], at: now).isEmpty)
        #expect(lead?.activity == .working(.other))
        send(.interrupt)
        #expect(sessions.codexProcesses.isEmpty)
        #expect(signal(.waiting).isEmpty)
    }

    @Test mutating func oneStatusChangeCannotCallTwoProjects() {
        send(.preToolUse, Self.computer)
        send(.preToolUse, "Bash", session: "b")
        send(.permissionRequest, "Bash", session: "b")
        #expect(signal(.waiting).count == 1)
        #expect(lead?.id == "b")
        #expect(signal(.waiting).isEmpty)
        #expect(sessions.sessions.filter { $0.activity == .asking }.count == 1)
    }

    @Test mutating func aDelayedReviewIsNotMistakenForAHumanApproval() {
        send(.preToolUse, "Bash")
        send(.permissionRequest, "Bash")
        let review = CodexSignal(process: 1, kind: .automatic, time: now - 0.01)
        wait(6)
        #expect(sessions.receive([], at: now).isEmpty)
        wait(4)
        #expect(sessions.receive([review], at: now).isEmpty)
        #expect(sessions.codexProcesses.isEmpty)
        #expect(lead?.activity == .working(.run))
    }

    @Test mutating func aRequestAlreadyAnsweredInTheSameBatchIsSilent() {
        send(.preToolUse, Self.computer)
        send(.permissionRequest, Self.computer, after: 0.01)
        #expect(lead?.requests.count == 1)
        let batch = [CodexSignal(process: 1, kind: .waiting, time: now), CodexSignal(process: 1, kind: .resolved, time: now + 1)]
        wait(5)
        #expect(sessions.receive(batch, at: now).isEmpty)
        #expect(sessions.receive(batch, at: now).isEmpty)
        #expect(lead?.activity == .working(.other))
        #expect(signal(.waiting).count == 1)
        #expect(send(.postToolUse, Self.computer) == [.answered])
        #expect(sessions.codexProcesses.isEmpty)
    }

    @Test mutating func withNoDiagnosticsOnlyAnExplicitHookCanCall() {
        send(.preToolUse, "Bash")
        send(.permissionRequest, "Bash")
        wait(CodexApproval.patience)
        #expect(sessions.receive([], at: now).count == 1)
        #expect(lead?.activity == .asking)
        #expect(sessions.codexProcesses.isEmpty)
        #expect(send(.postToolUse, "Bash") == [.answered])
    }

    @Test mutating func theEndOfAnotherCallOfTheSameToolIsNotAnAnswer() {
        send(.preToolUse, "Bash", id: "first")
        send(.preToolUse, "Bash", id: "second")
        send(.permissionRequest, "Bash")
        signal(.waiting)
        send(.postToolUse, "Bash", id: "first")
        #expect(lead?.activity == .asking)
        #expect(send(.postToolUse, "Bash", id: "second") == [.answered])
    }

    @Test mutating func aLateHookCannotBringBackAFinishedCommand() {
        send(.preToolUse, "Bash")
        send(.postToolUse, "Bash")
        var late = AgentMessage(.permissionRequest, session: "a", time: now - 0.03)
        late.program = .codex
        late.tool = "Bash"
        #expect(sessions.receive(late, at: now).isEmpty)
        #expect(sessions.codexProcesses.isEmpty)
        #expect(lead?.activity == .thinking)
    }

    @Test mutating func permissionCanReachTheAppBeforeTheStartOfTheTool() {
        send(.userPromptSubmit)
        send(.permissionRequest, "Bash")
        send(.preToolUse, "Bash", id: "first", after: 0.01)
        send(.preToolUse, "Bash", id: "second", after: 0.01)
        signal(.waiting)
        send(.postToolUse, "Bash", id: "second")
        #expect(lead?.activity == .asking)
        #expect(send(.postToolUse, "Bash", id: "first") == [.answered])
    }

    @Test mutating func aWholeTurn() {
        #expect(send(.userPromptSubmit, turn: "1") == [.appeared, .started])
        send(.preModelRequest)
        #expect(lead?.activity == .thinking)
        #expect(lead?.program == .codex)
        for (name, work) in [("Bash", AgentWork.run), ("apply_patch", .edit), ("view_image", .read), ("mcp__shop__orders", .other)] {
            send(.postModelRequest, request: .completed)
            send(.preToolUse, name)
            #expect(lead?.activity == .working(work))
            send(.postToolUse, name)
            #expect(lead?.activity == .thinking)
        }
        guard case .finished = send(.stop).last else { return #expect(Bool(false)) }
        #expect(lead?.activity == .done)
    }

    @Test mutating func manySessionsShareOneProcess() {
        send(.userPromptSubmit)
        send(.userPromptSubmit, session: "b")
        #expect(sessions.sessions.count == 2)
        _ = sessions.processEnded(1, at: now)
        #expect(sessions.sessions.allSatisfy { $0.activity == .leaving })
    }

    @Test mutating func aSecondTryIsNotAFailure() {
        send(.userPromptSubmit)
        for _ in 0..<3 {
            send(.postModelRequest, request: .failed)
            #expect(send(.preModelRequest, after: 3.6).isEmpty)
            #expect(lead?.activity == .thinking)
        }
        send(.postModelRequest, request: .completed)
        #expect(wait(60).isEmpty)
        #expect(lead?.activity == .thinking)
    }

    @Test mutating func silenceAfterAFailedRequestIsTheEnd() {
        send(.userPromptSubmit)
        send(.postModelRequest, request: .failed)
        #expect(wait(AgentSession.patience - 0.1).isEmpty)
        guard case .failed(let session) = wait(0.2).first else { return #expect(Bool(false)) }
        #expect(session.activity == .failed)
        #expect(session.failure == .unknown)
        #expect(send(.userPromptSubmit) == [.started])
        #expect(lead?.activity == .thinking)
    }

    @Test mutating func anInterruptOrAnotherAgentIsNotAFailure() {
        send(.userPromptSubmit)
        send(.postModelRequest, request: .cancelled)
        send(.interrupt)
        #expect(lead?.activity == .stopped)
        send(.userPromptSubmit)
        send(.postModelRequest, agent: "x", request: .failed)
        #expect(wait(30).isEmpty)
        #expect(lead?.activity == .thinking)
    }

    @Test mutating func aRequestAfterTheTurnDoesNotWakeIt() {
        send(.userPromptSubmit)
        send(.stop)
        send(.preModelRequest)
        send(.postModelRequest, request: .failed)
        // A command that ran in the background
        send(.postToolUse, "Bash", id: "old")
        #expect(lead?.activity == .done || lead?.activity == .idle)
    }

    @Test mutating func aToolThatCouldNotStartIsForgotten() {
        send(.userPromptSubmit)
        send(.preToolUse, "view_image")
        #expect(lead?.activity == .working(.read))
        send(.postModelRequest, request: .completed)
        #expect(lead?.activity == .thinking)
        send(.preToolUse, "Bash")
        send(.postModelRequest, request: .completed, after: 0.01)
        #expect(lead?.activity == .working(.run), "the two overtake each other")
    }

    @Test mutating func aQuestionStaysUntilItsAnswer() {
        send(.userPromptSubmit, turn: "1")
        #expect(send(.preToolUse, "request_user_input_async").contains { if case .asked = $0 { true } else { false } })
        send(.postToolUse, "request_user_input_async", after: 0.01)
        send(.preToolUse, "Bash")
        #expect(lead?.activity == .asking)
        #expect(lead?.hasQuestion == true)
        #expect(send(.userPromptSubmit, turn: "1").contains(.answered))
        #expect(lead?.activity == .working(.run), "the work went on meanwhile")
        send(.preToolUse, "request_user_input")
        #expect(lead?.hasQuestion == true)
        send(.postToolUse, "request_user_input")
        #expect(lead?.hasQuestion == false)
    }

    @Test mutating func aQuestionThatNobodyAnsweredEndsWithTheTurn() {
        send(.userPromptSubmit)
        send(.preToolUse, "request_user_input_async")
        send(.stop)
        #expect(lead?.activity == .done)
    }

    @Test mutating func wordsAddedToATurnDoNotStartAnother() {
        send(.userPromptSubmit, turn: "1")
        let start = lead?.turnStarted
        send(.permissionRequest, "Bash")
        signal(.waiting)
        send(.userPromptSubmit, turn: "1")
        #expect(lead?.activity == .asking)
        #expect(lead?.turnStarted == start)
        send(.userPromptSubmit, turn: "2")
        #expect(lead?.activity == .thinking)
        #expect(lead?.turnStarted == now)
    }

    @Test mutating func subagentsComeAndGo() {
        send(.userPromptSubmit)
        send(.preToolUse, "spawn_agent")
        send(.subagentStart, agent: "x")
        send(.postToolUse, "spawn_agent")
        send(.preToolUse, "Bash", agent: "x")
        #expect(lead?.helperCount == 1)
        send(.subagentStop, agent: "x")
        #expect(lead?.helperCount == 0)
    }

    @Test mutating func anEchoDoesNotBeginASession() {
        for event in [HookEvent.postToolUse, .preModelRequest, .postModelRequest, .interrupt, .subagentStop, .sessionEnd] {
            #expect(send(event).isEmpty)
        }
        #expect(sessions.sessions.isEmpty)
        send(.preToolUse, "Bash")
        #expect(lead?.activity == .working(.run))
    }
}
