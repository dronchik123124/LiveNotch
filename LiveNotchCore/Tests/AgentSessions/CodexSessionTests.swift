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
