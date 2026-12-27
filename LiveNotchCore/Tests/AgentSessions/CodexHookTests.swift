import Foundation
import Testing
@testable import LiveNotchCore

/// The numbers and names here were recorded with Codex 0.180.
struct CodexHookTests {
    private static let helper = "Library/Application Support/LiveNotch/bin/livenotch-hook"
    private static let path = "/home/somebody/.codex/hooks.json"
    private let hooks = HookFile(program: .codex, helper: helper)

    private func message(_ json: String, environment: [String: String] = [:]) -> AgentMessage? {
        AgentMessage(
            input: Data(json.utf8), name: nil, program: .codex, parent: 7, environment: environment, folder: "/home/somebody/Here",
            home: "/home/somebody", time: 10
        )
    }

    /// What Codex writes down after the person has trusted all of these hooks.
    private func config(for data: Data, except event: String = "", isEnabled: Bool = true) throws -> CodexConfig {
        let groups = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["hooks"] as? [String: [[String: Any]]])
        var text = "model = \"some\"\n\n[features]\nhooks = true\n"
        for (name, list) in groups where name != event {
            for (group, hooks) in list.enumerated() {
                for (index, hook) in (hooks["hooks"] as? [NSDictionary] ?? []).enumerated() {
                    let mark = try #require(CodexTrust.mark(of: hook, matcher: hooks["matcher"] as? String, for: name))
                    text += "\n[hooks.state.\"\(Self.path):\(CodexTrust.name(of: name)):\(group):\(index)\"]\ntrusted_hash = \"\(mark)\"\n"
                    if !isEnabled { text += "enabled = false\n" }
                }
            }
        }
        return CodexConfig(text)
    }

    @Test func theMarkIsTheOneThatCodexCounts() {
        let hook: NSDictionary = ["type": "command", "command": "/tmp/rec.sh PreToolUse", "async": true]
        #expect(CodexTrust.mark(of: hook, matcher: nil, for: "PreToolUse") == "sha256:ffa9dce5fb333da65108481d2d89198bec19898c0c865b96648a7f155286170f")
        let last: NSDictionary = ["type": "command", "command": "/tmp/rec.sh SessionEnd", "timeout": 1]
        #expect(CodexTrust.mark(of: last, matcher: nil, for: "SessionEnd") == "sha256:f0fb9ed3749a14eeb2445bd66da66207973a69af4f615508a84666b3540d9a7b")
        #expect(CodexTrust.name(of: "UserPromptSubmit") == "user_prompt_submit")
    }

    @Test func connectsNextToOtherToolsAndGoesWithoutATrace() throws {
        let old = Data("""
        {
          "hooks" : {
            "Stop" : [
              {
                "hooks" : [
                  {
                    "command" : "other",
                    "type" : "command"
                  }
                ]
              }
            ]
          }
        }
        """.utf8)
        let new = try hooks.connecting(HookEvent.codex, in: old)
        #expect(try hooks.connectedEvents(in: new) == Set(HookEvent.codex))
        #expect(try hooks.isUpToDate(with: HookEvent.codex, in: new))
        #expect(try hooks.disconnecting(new) == old)
        #expect(!HookEvent.codex.contains(.sessionStart))
        #expect(hooks.command(for: .stop) == "/bin/sh -c 'h=\"$HOME/\(Self.helper)\"; [ -x \"$h\" ] && \"$h\" Stop codex; exit 0'")
        // Nobody who is connected already should have to do it once more
        #expect(HookFile(helper: Self.helper).command(for: .stop) == "h=\"$HOME/\(Self.helper)\"; [ -x \"$h\" ] && \"$h\" Stop; exit 0")
    }

    @Test func waitsUntilEveryHookIsTrusted() throws {
        let other = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"other"}]}]}}"#.utf8)
        let data = try hooks.connecting(HookEvent.codex, in: other)
        func isTrusted(_ config: CodexConfig, path: String = Self.path) throws -> Bool { try hooks.isTrusted(in: data, at: ["/elsewhere", path], config: config) }
        #expect(try !isTrusted(CodexConfig("")))
        #expect(try isTrusted(config(for: data)))
        #expect(try !isTrusted(config(for: data), path: "/another/hooks.json"))
        #expect(try !isTrusted(config(for: data, except: "Stop")))
        #expect(try !isTrusted(config(for: data, isEnabled: false)))
        // Trust for what another tool had in the same place does not count
        #expect(try !isTrusted(config(for: Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "livenotch-hook", with: "x").utf8))))
    }

    @Test func seesThatHooksAreTurnedOff() {
        #expect(CodexConfig("[features]\nhooks = false # for now").hasHooksTurnedOff)
        #expect(CodexConfig("features.codex_hooks = false").hasHooksTurnedOff)
        #expect(!CodexConfig("hooks = false\n[features]\nother = false").hasHooksTurnedOff)
        #expect(!CodexConfig("").hasHooksTurnedOff)
    }

    @Test func nothingPrivateGetsThrough() throws {
        let secret = "TOP-SECRET"
        let fields = """
        "session_id":"s1","turn_id":"t1","transcript_path":"/home/somebody/\(secret).jsonl","cwd":"/home/somebody/\(secret)/Shop","model":"\(secret)",
        "permission_mode":"default","prompt":"\(secret)","tool_name":"Bash","tool_input":{"command":"\(secret)","description":"\(secret)"},
        "tool_response":"\(secret)","tool_use_id":"u1","last_assistant_message":"\(secret)","status":"failed","error":"\(secret)"
        """
        for event in HookEvent.codex {
            let message = try #require(message("{\"hook_event_name\":\"\(event.rawValue)\",\(fields)}"))
            #expect(!String(decoding: try JSONEncoder().encode(message), as: UTF8.self).contains(secret), "\(event)")
            #expect(message.program == .codex)
            #expect(message.project == "Shop")
            #expect(message.process == 7)
            #expect(message.request == (event == .postModelRequest ? .failed : nil))
            #expect(message.turn == (event == .userPromptSubmit ? "t1" : nil))
        }
    }

    @Test func chatsOfCodexWithItselfAreNotSessions() {
        #expect(message(#"{"hook_event_name":"UserPromptSubmit","session_id":"s","transcript_path":null}"#) == nil)
        #expect(message(#"{"hook_event_name":"UserPromptSubmit","session_id":"s"}"#) == nil)
    }

    @Test func aCodexInsideOfClaudeCodeIsNotTakenForIt() throws {
        let environment = ["CLAUDE_PID": "4242", "CLAUDE_PROJECT_DIR": "/home/somebody/Claude", "CLAUDE_CODE_SESSION_ID": "c", "TERM_PROGRAM": "ghostty"]
        let message = try #require(message(#"{"hook_event_name":"Stop","session_id":"s","cwd":"/x/Shop","transcript_path":"/t"}"#, environment: environment))
        #expect(message.process == 7)
        #expect(message.project == "Shop")
        #expect(message.terminal == "ghostty")
        #expect(self.message(#"{"hook_event_name":"Stop","transcript_path":"/t"}"#, environment: environment) == nil)
    }

    @Test(arguments: [
        ("collaborationspawn_agent", "spawn_agent"), ("message_userrequest_user_input", "request_user_input"),
        ("request_user_input_async", "request_user_input_async"), ("Bash", "Bash"), ("mcp__plan__update_plan", "mcp__plan__update_plan"),
    ])
    func aToolLosesItsNamespace(name: String, tool: String) {
        #expect(message("{\"hook_event_name\":\"PreToolUse\",\"session_id\":\"s\",\"transcript_path\":\"/t\",\"tool_name\":\"\(name)\"}")?.tool == tool)
    }

    @Test func ofAPlanOnlyTheStatesGetThrough() {
        let sent = message("""
        {"hook_event_name":"PostToolUse","session_id":"s","transcript_path":"/t","tool_name":"update_plan",
        "tool_input":{"plan":[{"step":"one","status":"completed"},{"step":"two","status":"in_progress"}]}}
        """)
        #expect(sent?.plan == .list([.init(state: .completed), .init(state: .current)]))
    }
}
