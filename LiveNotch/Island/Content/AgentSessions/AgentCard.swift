import LiveNotchCore
import SwiftUI

/// The open card: the character and all the sessions. A click on one brings its window forward.
struct AgentCard: View {
    @Environment(AgentModel.self) private var agents

    var body: some View {
        let side: CGFloat = switch agents.sessions.count {
        case ...1: 48
        case 2: 60
        default: 72
        }
        VStack(spacing: 6) {
            sessions(side: side)
            if !agents.limited.isEmpty { limits }
        }
        .padding(.bottom, 4)
        .padding(.leading, 18)
        .padding(.trailing, 22)
    }

    private var limits: some View {
        TimelineView(.everyMinute) { timeline in
            VStack(spacing: 0) {
                ForEach(agents.limited, id: \.self) { program in
                    if let limits = agents.limits[program] {
                        LimitLine(program: program, limits: limits.current(at: timeline.date.timeIntervalSince1970))
                    }
                }
            }
        }
    }

    private func sessions(side: CGFloat) -> some View {
        HStack(spacing: 10) {
            if let lead = agents.lead {
                VStack(spacing: 2) {
                    AgentSprite(session: lead, side: side)
                    if agents.settings.showsPuppies, lead.helperCount > 0 { Puppies(session: lead, side: side / 3) }
                }
                .frame(width: side)
                .accessibilityHidden(true)
            }
            // Counts only while somebody looks
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                if agents.sessions.count > 3 {
                    ScrollView { rows(at: timeline.date).scrollTargetLayout() }
                        .scrollTargetBehavior(.viewAligned)
                        .scrollIndicators(.never)
                        .frame(height: 3 * AgentRow.height)
                } else {
                    rows(at: timeline.date)
                }
            }
        }
    }

    private func rows(at date: Date) -> some View {
        VStack(spacing: 0) {
            ForEach(agents.sessions) { AgentRow(session: $0, seconds: date.timeIntervalSince1970 - $0.clockStart) }
        }
    }
}

private struct AgentRow: View {
    static let height: CGFloat = 38
    @Environment(IslandContent.self) private var content
    @Environment(AgentModel.self) private var agents
    @Environment(Localizer.self) private var localizer
    let session: AgentSession
    let seconds: Double

    var body: some View {
        if agents.reachable.contains(session.id) {
            Button {
                agents.focus(session)
                content.close()
            } label: { row }
            .buttonStyle(.pressable)
            .accessibilityHint(Text(verbatim: localizer("Shows its window")))
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 10) {
            Image(systemName: session.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(session.tint)
                .scaleEffect(session.activity == .ready ? 0.5 : 1)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                (Text(verbatim: agents.name(of: session, in: localizer)).fontWeight(.semibold) + program).font(.system(size: 13)).lineLimit(1)
                Text(verbatim: details)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(agents.sessions.count == 1 ? 2 : 1)
                    .minimumScaleFactor(0.92)
                    .foregroundStyle(session.activity == .asking ? AnyShapeStyle(session.tint) : AnyShapeStyle(.white.opacity(0.55)))
            }
            Spacer(minLength: 0)
            Text(verbatim: time)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(.white.opacity(0.4))
        }
        .frame(height: agents.sessions.count == 1 ? 48 : Self.height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// While all the sessions are of one kind, the character says it well enough.
    private var program: Text {
        guard agents.isMixed else { return Text(verbatim: "") }
        return Text(verbatim: "\u{2002}" + session.program.name).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.4))
    }

    /// The name of the tool gives way to the number of the step, both would not fit into one line.
    private var details: String {
        let words = if agents.settings.showsStep, let step = session.step {
            [localizer("\(step.number) of \(step.total)"), localizer(session.status)]
        } else {
            [localizer(session.status), session.toolName ?? ""]
        }
        return words.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }

    private var time: String {
        let time = Duration.seconds(max(seconds, 0).rounded(.down))
        let style = Duration.UnitsFormatStyle.units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: seconds < 3600 ? 1 : 2)
        return time.formatted(style.locale(localizer.locale))
    }
}
