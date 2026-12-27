import AppKit
import LiveNotchCore

/// Finds the versions of Claude Code or Codex on this Mac without starting any of them.
/// All the versions of a program share one file with hooks, so the oldest one decides which events can be asked for.
enum AgentInstalls {
    static func versions(of program: AgentProgram, home: URL = .homeDirectory) -> [AgentVersion] {
        switch program {
        case .claude:
            commands("claude", home: home).compactMap { version(of: $0, package: "@anthropic-ai/claude-code") } + desktop(home: home) + editors(home: home)
        // The copy inside the ChatGPT app is updated together with it
        case .codex: commands("codex", home: home).compactMap { version(of: $0, package: "@openai/codex") }
        }
    }

    /// The copy to ask about the limits: a command or the one inside the Claude app.
    static func newestClaude(from first: AgentVersion, home: URL = .homeDirectory) -> URL? {
        let found = commands("claude", home: home).map { ($0, version(of: $0, package: "@anthropic-ai/claude-code")) }
            + desktopCopies(home: home).flatMap(contents).map { ($0.appending(path: "Contents/MacOS/claude"), bundleVersion(of: $0)) }
        return found.compactMap { command, version in version.map { (command, $0) } }
            .filter { $0.1 >= first && FileManager.default.isExecutableFile(atPath: $0.0.path(percentEncoded: false)) }
            .max { $0.1 < $1.1 }?.0
    }

    /// The copy inside the ChatGPT app comes first, because it is always up to date.
    static func codex(home: URL = .homeDirectory) -> URL? {
        let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex")?.appending(path: "Contents/Resources")
        let copies = ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex"].compactMap { app?.appending(path: $0) }
        return (copies.filter { isProgram($0) } + commands("codex", home: home)).first
    }

    /// A folder can be entered, so it counts as executable too.
    private static func isProgram(_ file: URL) -> Bool {
        (try? file.resourceValues(forKeys: [.isRegularFileKey, .isExecutableKey])).map { $0.isRegularFile == true && $0.isExecutable == true } ?? false
    }

    private static func commands(_ name: String, home: URL) -> [URL] {
        let folders = [
            home.appending(path: ".local/bin"), home.appending(path: ".claude/local"), home.appending(path: ".npm-global/bin"),
            home.appending(path: ".bun/bin"), URL(filePath: "/opt/homebrew/bin"), URL(filePath: "/usr/local/bin"),
        ] + contents(of: home.appending(path: ".nvm/versions/node")).map { $0.appending(path: "bin") }
        return folders.map { $0.appending(path: name) }.filter { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }
    }

    /// The command is a link. Either the place it leads to is named after the version, or a package file lies near it.
    private static func version(of command: URL, package: String) -> AgentVersion? {
        var place = command.resolvingSymlinksInPath()
        for _ in 0..<4 {
            if let version = AgentVersion(in: place.lastPathComponent) { return version }
            place.deleteLastPathComponent()
            if let version = packageVersion(of: package, in: place) { return version }
        }
        return nil
    }

    private static func packageVersion(of name: String, in folder: URL) -> AgentVersion? {
        struct Package: Decodable {
            var name: String
            var version: String
        }
        guard
            let data = try? Data(contentsOf: folder.appending(path: "package.json")),
            let package = try? JSONDecoder().decode(Package.self, from: data), package.name == name
        else { return nil }
        return AgentVersion(in: package.version)
    }

    /// The desktop app keeps a copy of its own and updates it by itself, so only the newest one runs.
    private static func desktop(home: URL) -> [AgentVersion] {
        let versions = desktopCopies(home: home).flatMap { copy in
            [AgentVersion(in: copy.lastPathComponent)] + contents(of: copy).map(bundleVersion)
        }
        return [versions.compactMap(\.self).max()].compactMap(\.self)
    }

    private static func desktopCopies(home: URL) -> [URL] {
        let support = home.appending(path: "Library/Application Support/Claude")
        return contents(of: support.appending(path: "claude-code")) + contents(of: support.appending(path: "claude-code-fixed"))
    }

    private static func bundleVersion(of app: URL) -> AgentVersion? {
        guard app.pathExtension == "app" else { return nil }
        let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist"))
        return (info?["CFBundleShortVersionString"] as? String).flatMap(AgentVersion.init(in:))
    }

    /// Old copies of an extension stay on the disk, and extensions stay after their editor.
    private static func editors(home: URL) -> [AgentVersion] {
        let editors = [(".vscode", "com.microsoft.VSCode"), (".cursor", "com.todesktop.230313mzl4w4u92"), (".windsurf", "com.exafunction.windsurf")]
        return editors.compactMap { folder, app in
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil else { return nil }
            return contents(of: home.appending(path: folder).appending(path: "extensions"))
                .filter { $0.lastPathComponent.hasPrefix("anthropic.claude-code-") }
                .compactMap { AgentVersion(in: $0.lastPathComponent) }
                .max()
        }
    }

    private static func contents(of folder: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }
}
