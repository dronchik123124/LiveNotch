import CommonCrypto
import Foundation

/// The mark that Codex gives to a hook the person has trusted: a hash of what the hook does. Another command gets another mark.
/// Seen in Codex 0.180. If it ever counts differently, Live Notch only asks for a review that has been done already.
enum CodexTrust {
    /// Without a limit of its own a hook gets this many seconds.
    private static let timeout = 600

    /// "PreToolUse" is "pre_tool_use" there.
    static func name(of event: String) -> String {
        event.reduce(into: "") { name, letter in
            if letter.isUppercase, !name.isEmpty { name += "_" }
            name += letter.lowercased()
        }
    }

    static func mark(of handler: NSDictionary, matcher: String?, for event: String) -> String? {
        guard let command = handler["command"] as? String else { return nil }
        let hook: [String: Any] = [
            "type": "command", "command": command, "timeout": handler["timeout"] as? Int ?? timeout, "async": handler["async"] as? Bool ?? false,
        ]
        var identity: [String: Any] = ["event_name": name(of: event), "hooks": [hook]]
        identity["matcher"] = matcher
        guard let text = try? JSONSerialization.data(withJSONObject: identity, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = text.withUnsafeBytes { CC_SHA256($0.baseAddress, CC_LONG(text.count), &hash) }
        return "sha256:" + hash.map { String(format: "%02x", $0) }.joined()
    }
}

/// The few values of Codex's config.toml that matter here. It is not a whole reader of TOML:
/// a value that is written in another way than Codex does it counts as missing.
public struct CodexConfig: Equatable, Sendable {
    private static let hooks = "hooks.state."
    private var tables: [String: [String: String]] = [:]

    public init(_ text: String) {
        var table = ""
        for line in text.split(whereSeparator: \.isNewline) {
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]"), !line.hasPrefix("[[") {
                table = String(line.dropFirst().dropLast())
            } else if let sign = line.firstIndex(of: "="), !line.hasPrefix("#") {
                let key = line[..<sign].trimmingCharacters(in: .whitespaces)
                tables[table, default: [:]][key] = line[line.index(after: sign)...].trimmingCharacters(in: .whitespaces)
            }
        }
    }

    /// The person has turned off every hook, under the present name of the switch or the old one.
    public var hasHooksTurnedOff: Bool {
        ["hooks", "codex_hooks"].contains { isFalse(tables["features"]?[$0]) || isFalse(tables[""]?["features." + $0]) }
    }

    func hookState(_ key: String) -> (mark: String?, isEnabled: Bool) {
        let name = key.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let state = tables[Self.hooks + "\"\(name)\""] ?? tables[Self.hooks + "'\(key)'"]
        return (state?["trusted_hash"].map { String($0.dropFirst().prefix { $0 != "\"" && $0 != "'" }) }, !isFalse(state?["enabled"]))
    }

    /// A comment may follow the value.
    private func isFalse(_ value: String?) -> Bool { value?.prefix { $0.isLetter } == "false" }
}
