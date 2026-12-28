/// Codex asks its hooks before deciding who will review a command. Computer Use can also
/// ask inside a running tool, with no permission hook at all.
struct CodexApproval: Equatable, Sendable {
    /// A batch of events can take ten seconds to reach disk in Codex 0.180.
    static let patience = 12.0
    /// The server can change status before the asynchronous helper starts.
    static let lead = 0.15
    var call: String?
    var hasHook: Bool
    var isWaiting = false
    var lastSignal = -Double.infinity

    static func isComputerUse(_ tool: String?) -> Bool {
        tool == "mcp__cua_repl__js" || tool == "mcp__cua_repljs"
    }
}

extension AgentSession {
    public var isComputerUse: Bool { program == .codex && CodexApproval.isComputerUse(tool) }

    mutating func watchApproval(_ message: AgentMessage) {
        guard message.time > turnEdge else { return }
        let hook = message.event == .permissionRequest
        let call = message.toolUse ?? calls.last { $0.tool == message.tool && $0.time <= message.time + CodexApproval.lead }?.id
        if let call, endedCalls.contains(call) { return }
        // Either hook can reach the socket first. A tool gets only one watch.
        if let index = requests.lastIndex(where: {
            guard let approval = $0.approval, $0.tool == message.tool, $0.agent == message.agent else { return false }
            if let call, let known = approval.call { return call == known }
            return approval.hasHook != hook && abs(message.time - $0.time) < Self.batch
        }) {
            if hook { requests[index].approval?.hasHook = true }
            if let call { requests[index].approval?.call = call }
            return
        }
        guard hook || CodexApproval.isComputerUse(message.tool) else { return }
        let approval = CodexApproval(call: call, hasHook: hook)
        requests.append(Request(agent: message.agent, tool: message.tool, time: message.time, approval: approval))
    }
}
