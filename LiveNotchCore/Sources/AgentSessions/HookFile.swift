import Foundation

/// The file with the hooks of Claude Code or Codex, as far as Live Notch touches it: adds its own hooks and takes them out again.
/// Everything else in the file stays the same to the byte.
public struct HookFile {
    public enum Trouble: Error, Equatable, Sendable {
        /// Not a JSON object, or its hooks have an unexpected form. Such a file is never changed.
        case unreadable
        /// The result would differ from the plan. It is better to change nothing.
        case unsafe
    }

    public let program: AgentProgram
    /// Where the helper lies, counted from the home folder. Claude Code drops every mark it does not know,
    /// so this path is the only way to recognise the hooks of Live Notch.
    public let helper: String
    /// Where an earlier version kept it. Such hooks are ours too, but out of date.
    public let oldHelper: String?

    /// - Parameters:
    ///   - helper: the path of the helper inside the home folder.
    ///   - oldHelper: the same for an earlier version, if it was somewhere else.
    public init(program: AgentProgram = .claude, helper: String, oldHelper: String? = nil) {
        self.program = program
        self.helper = helper
        self.oldHelper = oldHelper
    }

    /// Always ends well, even if Live Notch and its helper are long gone: a hook that fails is shown in every session.
    public func command(for event: HookEvent) -> String {
        let start = "h=\"$HOME/\(helper)\"; [ -x \"$h\" ] && \"$h\" \(event.rawValue)"
        return switch program {
        case .claude: start + "; exit 0"
        // Codex gives the command to the shell of the person, and not every shell understands this one
        case .codex: "/bin/sh -c '\(start) codex; exit 0'"
        }
    }

    /// The events that lead to the helper now. Nothing in the file changes.
    public func connectedEvents(in data: Data) throws(Trouble) -> Set<HookEvent> {
        Set(try ours(in: data).keys.compactMap(HookEvent.init(rawValue:)))
    }

    public static func hasHooksTurnedOff(in data: Data) -> Bool {
        let settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return settings?["disableAllHooks"] as? Bool == true || settings?["allowManagedHooksOnly"] as? Bool == true
    }

    /// The file with a group of its own for each event. Groups of other tools are not touched.
    public func connecting(_ events: [HookEvent], in data: Data) throws(Trouble) -> Data {
        let clean = try disconnecting(data)
        var text = try read(clean)
        do {
            if try hooks(in: text) == nil { try text.append("\"hooks\": {}", to: text.root, depth: 1) }
            for event in events {
                guard let hooks = text.root["hooks"] else { throw Trouble.unreadable }
                if let groups = hooks[event.rawValue] {
                    try text.append(group(for: event, indent: text.indent), to: groups, depth: 3)
                } else {
                    let group = group(for: event, indent: text.indent, margin: text.indent)
                    try text.append("\"\(event.rawValue)\": [\n\(group)\n]", to: hooks, depth: 2)
                }
            }
        } catch { throw .unreadable }

        guard try connectedEvents(in: text.data) == Set(events), Self.isSame(try disconnecting(text.data), clean) else { throw .unsafe }
        return text.data
    }

    /// Whether `connecting` would bring nothing new. The places of the hooks and the look of the file do not count,
    /// because Claude Code, other tools and the person write into it as well.
    public func isUpToDate(with events: [HookEvent], in data: Data) throws(Trouble) -> Bool {
        let present = try ours(in: data), wanted = try ours(in: connecting(events, in: Data("{}".utf8)))
        return present.keys == wanted.keys && present.allSatisfy { event, hooks in
            hooks.elementsEqual(wanted[event] ?? []) { $0.isSame(as: $1) }
        }
    }

    /// The file without the hooks of Live Notch and without the groups that they leave empty.
    public func disconnecting(_ data: Data) throws(Trouble) -> Data {
        var text = try read(data)
        do {
            while let (index, container) = try nextRemoval(in: text) { try text.remove(index, from: container) }
        } catch { throw .unreadable }
        return text.data
    }

    /// Exactly what `connecting` adds, for the person to read.
    public func preview(of events: [HookEvent]) -> String {
        let start = Data("{\n}".utf8)
        return (try? connecting(events, in: start)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private func read(_ data: Data) throws(Trouble) -> JSONText {
        guard let text = try? JSONText(data), let members = text.root.members else { throw .unreadable }
        // With two of them it is not clear which one counts
        guard members.count(where: { $0.key == "hooks" }) < 2 else { throw .unreadable }
        return text
    }

    private func hooks(in text: JSONText) throws(Trouble) -> JSONText.Value? {
        guard let hooks = text.root["hooks"] else { return nil }
        guard let events = hooks.members, Set(events.map(\.key)).count == events.count, events.allSatisfy({ $0.value.items != nil }) else {
            throw .unreadable
        }
        return hooks
    }

    private struct Hook {
        /// Nothing when the hook hears about every tool.
        var matcher: String?
        var handler: NSDictionary
        /// The number of its group and its own number in it.
        var place: (Int, Int)

        func isSame(as other: Hook) -> Bool { matcher == other.matcher && handler == other.handler }
    }

    /// The hooks of Live Notch under the names of their events. Another version may know events that this one does not.
    private func ours(in data: Data) throws(Trouble) -> [String: [Hook]] {
        let text = try read(data)
        var found: [String: [Hook]] = [:]
        for event in try hooks(in: text)?.members ?? [] {
            for (groupIndex, group) in (event.value.items ?? []).enumerated() {
                let matcher = group["matcher"].flatMap(text.content) as? String
                for (index, handler) in (group["hooks"]?.items ?? []).enumerated() where isOurs(handler, in: text) {
                    found[event.key, default: []].append(Hook(
                        matcher: matcher == "" || matcher == "*" ? nil : matcher, handler: text.content(of: handler) as? NSDictionary ?? [:],
                        place: (groupIndex, index)
                    ))
                }
            }
        }
        return found
    }

    /// Whether Codex runs all the hooks of Live Notch. It passes over a hook until the person has looked at it and trusted it.
    /// - Parameters:
    ///   - paths: the ways to this file that Codex may have written down.
    ///   - config: its config.toml, where it keeps the answers.
    public func isTrusted(in data: Data, at paths: [String], config: CodexConfig) throws(Trouble) -> Bool {
        try ours(in: data).allSatisfy { event, hooks in
            hooks.allSatisfy { hook in
                guard let mark = CodexTrust.mark(of: hook.handler, matcher: hook.matcher, for: event) else { return false }
                return paths.contains { path in
                    let state = config.hookState("\(path):\(CodexTrust.name(of: event)):\(hook.place.0):\(hook.place.1)")
                    return state.mark == mark && state.isEnabled
                }
            }
        }
    }

    private func isOurs(_ handler: JSONText.Value, in text: JSONText) -> Bool {
        guard let command = handler["command"].flatMap(text.content) as? String else { return false }
        return [helper, oldHelper].compactMap(\.self).contains { command.contains("/" + $0 + "\"") }
    }

    /// The smallest thing to take out next. When the last of our hooks goes, so does what it was alone in.
    private func nextRemoval(in text: JSONText) throws(Trouble) -> (Int, JSONText.Value)? {
        guard let hooks = try hooks(in: text), let events = hooks.members else { return nil }
        for (eventIndex, event) in events.enumerated() {
            let groups = event.value.items ?? []
            for (groupIndex, group) in groups.enumerated() {
                guard let handlers = group["hooks"], let items = handlers.items else { continue }
                guard let index = items.firstIndex(where: { isOurs($0, in: text) }) else { continue }
                if items.count > 1 { return (index, handlers) }
                if groups.count > 1 { return (groupIndex, event.value) }
                if events.count > 1 { return (eventIndex, hooks) }
                return text.root.members?.firstIndex { $0.key == "hooks" }.map { ($0, text.root) }
            }
        }
        return nil
    }

    private func group(for event: HookEvent, indent: String, margin: String = "") -> String {
        let command = command(for: event).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let lines = [
            "{",
            indent + "\"hooks\": [",
            indent + indent + "{",
            indent + indent + indent + "\"type\": \"command\",",
            indent + indent + indent + "\"command\": \"\(command)\",",
            // Claude Code has no time limit in the background, but the helper has one of its own
            indent + indent + indent + (event.runsInBackground ? "\"async\": true" : "\"timeout\": 1"),
            indent + indent + "}",
            indent + "]",
            "}",
        ]
        return lines.map { margin + $0 }.joined(separator: "\n")
    }

    private static func isSame(_ one: Data, _ other: Data) -> Bool {
        guard let first = essence(of: one), let second = essence(of: other) else { return false }
        return first.isEqual(second)
    }

    /// The settings without empty lists of hooks, which mean nothing and may go together with ours.
    private static func essence(of data: Data) -> NSDictionary? {
        guard var settings = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let hooks = settings["hooks"] as? [String: Any] {
            let full = hooks.filter { ($0.value as? [Any])?.isEmpty != true }
            settings["hooks"] = full.isEmpty ? nil : full
        }
        return settings as NSDictionary
    }
}
