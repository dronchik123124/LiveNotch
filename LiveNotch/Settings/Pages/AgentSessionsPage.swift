import LiveNotchCore
import SwiftUI

struct AgentSessionsPage: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AgentModel.self) private var agents
    @Environment(AgentConnections.self) private var connections

    var body: some View {
        @Bindable var settings = settings
        let isOn = settings.preferences.agents.isOn

        SettingsCard {
            ToggleRow(
                "Agent Sessions",
                note: "Shows the status of your Claude Code and Codex sessions: what they do, and when one of them waits for you.",
                demo: .sessions, isOn: $settings.preferences.agents.isOn
            )
        }
        .task { connections.check() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in connections.check() }
        // The hooks stay where they are when this is off, so the way to take them out stays too
        if isOn || connections.all.contains(where: \.isConnected) { ConnectionCard(isOn: isOn) }
        if isOn {
            if connections.all.contains(where: \.isConnected) { LimitsCard() }
            news($settings.preferences.agents)
            look($settings.preferences.agents)
        }
    }

    private func news(_ agents: Binding<AgentSettings>) -> some View {
        SettingsCard("News under the island") {
            ToggleRow("Needs your permission", note: "The closed island grows for a moment and says which session it is.", demo: .sessionAsks, isOn: agents.peeksRequests)
            RowDivider()
            ToggleRow("Finished", note: "Tells that the work is done and the answer waits for you.", demo: .sessionDone, isOn: agents.peeksResults)
            RowDivider()
            ToggleRow(
                "Stopped by an error", note: "Tells that a session could not go on, and why if that is known.",
                demo: .sessionFails, isOn: agents.peeksFailures
            )
            RowDivider()
            ToggleRow("Sound when a session waits for you", isOn: Binding(
                get: { agents.wrappedValue.soundsRequests },
                set: { isOn in
                    agents.wrappedValue.soundsRequests = isOn
                    if isOn { AgentSound.play() }
                }
            ))
        }
    }

    private func look(_ settings: Binding<AgentSettings>) -> some View {
        SettingsCard("Look") {
            SliderRow(
                "Show the result",
                note: "Then the session waits for you for 30 seconds, sleeps for 30 more, and the island hides. If you are away from the Mac, the result waits for you.",
                demo: .sessionLeaves, value: settings.idleDuration, in: AgentSettings.idleRange, step: 1, dots: 8,
                text: "\(Int(settings.wrappedValue.idleDuration)) s"
            )
            RowDivider()
            SliderRow(
                "Stay in the card", note: "After the island has hidden, click the notch to find the session in the card, or swipe right on the notch to bring the small island back.",
                demo: .sessionReturns, value: settings.stay, in: AgentSettings.stayRange, step: 1, dots: 7,
                text: "\(Int(settings.wrappedValue.stay)) min"
            )
            RowDivider()
            ToggleRow("Project names", note: "Turn them off when other people can see your screen.", demo: .projectNames, isOn: settings.showsProjects)
            RowDivider()
            ToggleRow("Mini characters", note: "One for each subagent, three at most.", demo: .helpers, isOn: settings.showsPuppies)
            RowDivider()
            ToggleRow("Step of the plan", note: "The card says which step of its plan a session is on, such as 2 of 3. Without a plan there is nothing to show.", demo: .plan, isOn: settings.showsStep)
            RowDivider()
            characters(for: .claude, chosen: settings.character)
            RowDivider()
            characters(for: .codex, chosen: settings.codexCharacter)
        }
    }

    private func characters(for program: AgentProgram, chosen: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            LText("Character for \(program.name)").font(.system(size: 13)).padding(.horizontal, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(agents.characters.filter { $0.id != "dog" }) { sheet in
                    // The name comes from the drawing itself, so there is nothing to translate
                    ChoiceTile("\(sheet.set.name)", isChosen: agents.character(for: program) === sheet) {
                        chosen.wrappedValue = sheet.id
                    } picture: {
                        Sprite(sheet: sheet, steps: sheet.set.steps(for: .sit), side: 48)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black)
                    }
                }
            }
        }
        .padding(10)
    }
}

private struct LimitsCard: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AgentModel.self) private var agents
    @Environment(AgentConnections.self) private var connections

    var body: some View {
        @Bindable var settings = settings
        SettingsCard("Limits") {
            ToggleRow(
                "Limits of your plan",
                note: "How much of the five hours and of the week is used up. The card with the sessions shows it too. Live Notch asks Claude Code and Codex on this Mac for the numbers, no more than once in a few minutes. It costs no tokens, and your keys stay with them.",
                isOn: $settings.preferences.agents.showsLimits
            )
            if settings.preferences.agents.showsLimits {
                ForEach(connections.all.filter(\.isConnected), id: \.program) { connection in
                    RowDivider()
                    row(for: connection.program)
                }
            }
        }
        .onAppear { agents.askForLimits() }
    }

    @ViewBuilder
    private func row(for program: AgentProgram) -> some View {
        if let limits = agents.limits[program] {
            LimitRows(program: program, limits: limits)
        } else if agents.silent.contains(program) {
            StatusRow(text: "\(program.name) did not tell its limits. It has to be up to date and signed in with a subscription.")
        } else {
            StatusRow(text: "Asking \(program.name) for its limits", symbol: "hourglass")
        }
    }
}

private struct ConnectionCard: View {
    let isOn: Bool

    @Environment(AgentConnections.self) private var connections

    var body: some View {
        let shown = isOn ? connections.all : connections.all.filter(\.isConnected)
        SettingsCard("Connection") {
            ForEach(shown, id: \.program) { connection in
                ConnectionRows(connection: connection, isOn: isOn)
                if isOn || connection !== shown.last { RowDivider() }
            }
            if isOn {
                StatusRow(
                    text: "Live Notch learns the name of the project folder, what happens, the name of the tool, the number of the step in the plan and the app the session runs in. Your prompts, commands, files and the answers are dropped at once and go nowhere.",
                    symbol: "lock.fill"
                )
            }
        }
    }
}

/// Nothing is written into the settings of Claude Code or Codex before the person has seen it and agreed.
private struct ConnectionRows: View {
    let connection: HookConnection
    let isOn: Bool

    private var name: String { connection.program.name }

    var body: some View {
        if !isOn {
            StatusRow(text: "\(name) still reports to Live Notch, but nothing is shown while this is off.") { disconnect }
        } else if let preview = connection.preview {
            ConnectionAgreement(connection: connection, preview: preview)
        } else {
            status
        }
        if connection.hasFailed {
            RowDivider()
            StatusRow(text: "The settings of \(name) could not be changed. They are as they were.", isTrouble: true)
        }
        if isOn, connection.state != .missing { troubles }
    }

    private var disconnect: some View { Button(action: connection.disconnect) { LText("Disconnect") } }

    @ViewBuilder
    private var troubles: some View {
        if connection.areHooksOff {
            RowDivider()
            StatusRow(text: "Hooks are turned off in the settings of \(name), so it reports nothing.", isTrouble: true)
        }
        if let version = connection.oldVersion {
            switch connection.program {
            case .claude where connection.state == .connected:
                RowDivider()
                StatusRow(text: "Claude Code \(version.description) does not report when you press Esc. The character may look busy for a while then.")
            case .claude: EmptyView()
            case .codex:
                RowDivider()
                StatusRow(text: "Codex \(version.description) in the terminal is too old for this. Update it, or it will warn about the hooks in every session.", isTrouble: true)
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch connection.state {
        case .unknown: EmptyView()
        case .missing: StatusRow(text: "\(name) was not found on this Mac.")
        case .disconnected:
            StatusRow(text: "\(name) does not report to Live Notch yet.") { Button(action: connection.prepare) { LText("Connect") } }
        case .connected:
            StatusRow(text: "\(name) is connected. A session appears with its next event.", symbol: "checkmark.circle.fill") { disconnect }
        case .untrusted:
            StatusRow(text: HookConnection.trustText, isTrouble: true) { disconnect }
        case .outdated:
            StatusRow(text: "Connected, but \(name) can report more or differently now.", isTrouble: true) {
                Button(action: connection.prepare) { LText("Update") }
                disconnect
            }
        case .unreadable:
            StatusRow(text: "Live Notch does not understand the file \(connection.place) and will not touch it. It may have a mistake in it.", isTrouble: true) {
                Button(action: connection.check) { LText("Try again") }
            }
        }
    }
}

extension HookConnection {
    /// Only the person can do this. Codex would not let an app answer for them, and it is right.
    static let trustText: LocalizedStringResource =
        "Codex is waiting for you to trust the new hooks. In the ChatGPT app open Settings > Hooks, in the terminal type /hooks. Until then it reports nothing."
}

/// Shows what exactly will be written, before anything is.
struct ConnectionAgreement: View {
    let connection: HookConnection
    let preview: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LText("This will be added to \(connection.place). The rest of the file stays as it is, and a copy of it is kept.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: preview)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
            .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            HStack {
                Spacer()
                Button(action: connection.cancel) { LText("Cancel") }
                Button(action: connection.connect) { LText("Add") }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}
