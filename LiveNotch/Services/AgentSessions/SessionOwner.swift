import AppKit
import LiveNotchCore

/// Finds the app whose window a session runs in: a terminal, an editor or the desktop app.
@MainActor
enum SessionOwner {
    static func app(of session: AgentSession) -> URL? {
        if let process = session.process, let app = parentApp(of: process) { return app }
        // tmux, screen and the background server of Codex run apart from the terminal, but remember where they were started
        if let app = session.app, let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) { return place }
        let known = session.terminal.flatMap { terminals[$0] }
        return known.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    /// The names that terminals give themselves in TERM_PROGRAM.
    private static let terminals = [
        "Apple_Terminal": "com.apple.Terminal",
        "iTerm.app": "com.googlecode.iterm2",
        "ghostty": "com.mitchellh.ghostty",
        "WezTerm": "com.github.wez.wezterm",
        "WarpTerminal": "dev.warp.Warp-Stable",
        "vscode": "com.microsoft.VSCode",
    ]

    private static func parentApp(of process: Int32) -> URL? {
        var process = process
        // A chain of parents is short, the limit only guards against a loop
        for _ in 0..<32 {
            guard process > 1 else { return nil }
            if let app = NSRunningApplication(processIdentifier: process), app.activationPolicy == .regular { return app.bundleURL }
            guard let parent = ProcessTree.parent(of: process), parent != process else { return nil }
            process = parent
        }
        return nil
    }
}
