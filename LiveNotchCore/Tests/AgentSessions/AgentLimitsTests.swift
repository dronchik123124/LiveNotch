import Foundation
import Testing
@testable import LiveNotchCore

struct AgentLimitsTests {
    private static let claude = Data("""
    {"oauthAccount":{"emailAddress":"x"},"cachedUsageUtilization":{"fetchedAtMs":1798330000000,"accountUuid":"x","utilization":{
    "five_hour":{"utilization":47.5,"resets_at":"2026-12-27T05:20:00+00:00","locked_reason":null},
    "seven_day":{"utilization":19,"resets_at":"2027-01-01T13:00:00.123456+00:00"},"seven_day_opus":null,"limits":[]}}}
    """.utf8)

    private static func codex(_ limits: String) -> Data { Data("{\"id\":2,\"result\":{\"rateLimits\":\(limits),\"accountId\":\"x\"}}".utf8) }

    @Test func readsTheAnswerOfClaudeCode() throws {
        let limits = try #require(AgentLimits(claude: Self.claude, since: 1_798_329_990))
        #expect(limits.hours == .init(used: 48, resetsAt: 1_798_348_800))
        #expect(limits.week?.used == 19)
        #expect(limits.week?.resetsAt.map { Int($0) } == 1_798_808_400)
        #expect(AgentLimits(claude: Self.claude, since: 1_798_330_001) == nil, "too old")
        #expect(AgentLimits(claude: Data("{}".utf8), since: 0) == nil)
    }

    @Test func readsTheAnswerOfCodex() throws {
        let hours = #"{"usedPercent":1,"windowDurationMins":300,"resetsAt":1798332249}"#
        let week = #"{"usedPercent":130,"windowDurationMins":10080,"resetsAt":1798919049}"#
        let limits = try #require(AgentLimits(codex: Self.codex("{\"primary\":\(hours),\"secondary\":\(week)}")))
        #expect(limits.hours == .init(used: 1, resetsAt: 1_798_332_249))
        #expect(limits.week == .init(used: 100, resetsAt: 1_798_919_049))
        // Some plans have only a week, and it comes first
        let single = try #require(AgentLimits(codex: Self.codex("{\"primary\":\(week),\"secondary\":null}")))
        #expect(single.hours == nil)
        #expect(single.week?.used == 100)
        #expect(AgentLimits(codex: Self.codex(#"{"primary":null,"secondary":null}"#)) == nil)
        #expect(AgentLimits(codex: Data(#"{"id":2,"error":{"code":-32600,"message":"sign in"}}"#.utf8)) == nil)
    }

    @Test func findsTheAnswerBetweenOtherLines() {
        #expect(AgentLimits.isCodexAnswer(Self.codex("{}")))
        #expect(AgentLimits.isCodexAnswer(Data(#"{"id":2,"error":{}}"#.utf8)))
        #expect(!AgentLimits.isCodexAnswer(Data(#"{"id":1,"result":{}}"#.utf8)))
        #expect(!AgentLimits.isCodexAnswer(Data(#"{"method":"remoteControl/status/changed","params":{}}"#.utf8)))
        let lines = AgentLimits.codexQuestion.split(separator: UInt8(ascii: "\n"))
        #expect(lines.count == 3)
        #expect(lines.allSatisfy { (try? JSONSerialization.jsonObject(with: Data($0))) != nil })
        #expect(AgentLimits.codexQuestion.last == UInt8(ascii: "\n"))
    }

    @Test func aWindowThatIsOverIsEmpty() throws {
        let limits = try #require(AgentLimits(hours: .init(used: 80, resetsAt: 100), week: .init(used: 40, resetsAt: 1000)))
        #expect(limits.current(at: 99) == limits)
        #expect(limits.current(at: 100).hours == .init(used: 0, resetsAt: nil))
        #expect(limits.current(at: 100).week?.used == 40)
    }
}
