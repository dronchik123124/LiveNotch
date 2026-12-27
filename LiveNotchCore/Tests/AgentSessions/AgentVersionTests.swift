import Testing
@testable import LiveNotchCore

struct AgentVersionTests {
    @Test(arguments: [
        ("2.1.322", AgentVersion(2, 1, 322)), ("anthropic.claude-code-2.1.251-darwin-arm64", AgentVersion(2, 1, 251)),
        ("claude", nil), ("2.1", nil), ("1.2.3.4", nil), ("99999999999999999999.1.1", nil),
    ])
    func findsTheVersionInAName(name: String, version: AgentVersion?) {
        #expect(AgentVersion(in: name) == version)
    }

    @Test func newEventsWaitForTheOldestInstalledVersion() {
        let old = AgentVersion(2, 1, 322), new = AgentVersion(2, 1, 354)
        #expect(!HookEvent.supported(by: [new, old]).contains(.interrupt))
        #expect(HookEvent.supported(by: [new]) == HookEvent.claude)
        #expect(HookEvent.supported(by: []) == HookEvent.claude.filter { $0 != .interrupt })
        #expect(AgentVersion(2, 1, 9) < AgentVersion(2, 1, 10))
        #expect(AgentVersion(2, 1, 9) < AgentVersion(2, 2, 0))
    }
}
