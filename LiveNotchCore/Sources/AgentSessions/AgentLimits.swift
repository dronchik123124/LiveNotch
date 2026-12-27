import Foundation

/// How much of a subscription is used up: in the window of five hours and in the week.
public struct AgentLimits: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        /// In percent, from 0 to 100.
        public var used: Int
        public var resetsAt: Double?

        public init(used: Int, resetsAt: Double?) {
            self.used = min(max(used, 0), 100)
            self.resetsAt = resetsAt
        }

        /// After its end a window is empty again, even if nobody has asked since.
        func current(at time: Double) -> Window {
            guard let resetsAt, resetsAt <= time else { return self }
            return Window(used: 0, resetsAt: nil)
        }
    }

    public var hours: Window?
    public var week: Window?

    public init?(hours: Window?, week: Window?) {
        guard hours != nil || week != nil else { return nil }
        self.hours = hours
        self.week = week
    }

    public func current(at time: Double) -> AgentLimits {
        var limits = self
        limits.hours = hours?.current(at: time)
        limits.week = week?.current(at: time)
        return limits
    }
}

/// The questions to Claude Code and Codex, and how to read their answers. Both programs ask about their own account by themselves,
/// so nobody here ever sees a key. Only the percents and the times are read.
extension AgentLimits {
    /// Prints the limits and ends, without a word to a model. No settings are loaded, so no hooks run and no servers start.
    public static let claudeQuestion = [
        "-p", "/usage", "--output-format", "json", "--no-session-persistence", "--setting-sources", "", "--strict-mcp-config",
        // Should it ever take this for words to a model, it may not go far
        "--max-budget-usd", "0.01",
    ]
    /// An older one has not been tried, and it might send the command to a model.
    public static let firstClaude = AgentVersion(2, 1, 357)

    /// Claude Code prints the limits for people to read and writes the same numbers into this file.
    public static let claudeFile = ".claude.json"

    /// - Parameter start: older numbers than this are of no use.
    public init?(claude file: Data, since start: Double) {
        struct File: Decodable {
            struct Cache: Decodable {
                struct Windows: Decodable {
                    var five_hour: Limit?
                    var seven_day: Limit?
                }
                struct Limit: Decodable {
                    var utilization: Double
                    var resets_at: String?
                }

                var fetchedAtMs: Double
                var utilization: Windows
            }

            var cachedUsageUtilization: Cache
        }

        guard let cache = (try? JSONDecoder().decode(File.self, from: file))?.cachedUsageUtilization, cache.fetchedAtMs / 1000 >= start else { return nil }
        func window(_ limit: File.Cache.Limit?) -> Window? {
            limit.map { Window(used: Int($0.utilization.rounded()), resetsAt: $0.resets_at.flatMap(Self.time)) }
        }
        self.init(hours: window(cache.utilization.five_hour), week: window(cache.utilization.seven_day))
    }

    /// Some of the times have fractions of a second.
    private static func time(_ text: String) -> Double? {
        let plain = Date.ISO8601FormatStyle()
        return ((try? plain.parse(text)) ?? (try? plain.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon).parse(text)))?
            .timeIntervalSince1970
    }

    public static let codexArguments = ["app-server", "--listen", "stdio://"]

    /// The greeting and the question, one in a line.
    public static let codexQuestion = Data("""
    {"id":1,"method":"initialize","params":{"clientInfo":{"name":"live-notch","title":"Live Notch","version":"1"}}}
    {"method":"initialized"}
    {"id":2,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":true}}

    """.utf8)

    /// Whether this line is the answer, a good or a bad one. Codex says other things in between.
    public static func isCodexAnswer(_ line: Data) -> Bool {
        struct Answer: Decodable { var id: Int }
        return (try? JSONDecoder().decode(Answer.self, from: line))?.id == 2
    }

    public init?(codex answer: Data) {
        struct Answer: Decodable {
            struct Result: Decodable { var rateLimits: Limits }
            struct Limits: Decodable {
                var primary: Limit?
                var secondary: Limit?
            }
            struct Limit: Decodable {
                var usedPercent: Double
                var windowDurationMins: Double?
                var resetsAt: Double?
            }

            var result: Result
        }

        guard let limits = (try? JSONDecoder().decode(Answer.self, from: answer))?.result.rateLimits else { return nil }
        // Which of the two comes first depends on the plan, their length does not
        func window(of minutes: Double) -> Window? {
            [limits.primary, limits.secondary].compactMap(\.self).first { $0.windowDurationMins == minutes }
                .map { Window(used: Int($0.usedPercent.rounded()), resetsAt: $0.resetsAt) }
        }
        self.init(hours: window(of: 5 * 60), week: window(of: 7 * 24 * 60))
    }
}
