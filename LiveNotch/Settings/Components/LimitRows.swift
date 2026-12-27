import LiveNotchCore
import SwiftUI

/// The limits of one program with the times when they begin anew.
struct LimitRows: View {
    @Environment(Localizer.self) private var localizer
    let program: AgentProgram
    let limits: AgentLimits

    var body: some View {
        TimelineView(.everyMinute) { timeline in
            let limits = limits.current(at: timeline.date.timeIntervalSince1970)
            VStack(alignment: .leading, spacing: 7) {
                Text(verbatim: program.name)
                if let hours = limits.hours { row("5 hours", hours, now: timeline.date) }
                if let week = limits.week { row("Week", week, now: timeline.date) }
            }
            .font(.system(size: 13))
            .padding(12)
        }
    }

    private func row(_ title: LocalizedStringResource, _ window: AgentLimits.Window, now: Date) -> some View {
        HStack(spacing: 10) {
            LText(title).frame(width: 62, alignment: .leading)
            LimitBar(window: window, plain: .accentColor).frame(height: 6)
            Text(verbatim: "\(window.used)%").monospacedDigit().foregroundStyle(.primary).frame(width: 38, alignment: .trailing)
            Group {
                if let time = window.resetsAt { LText("resets \(words(for: Date(timeIntervalSince1970: time), now: now))") } else { Color.clear }
            }
            .frame(width: 118, height: 15, alignment: .trailing)
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func words(for date: Date, now: Date) -> String {
        // Days ahead the hour does not matter yet
        let style = Date.FormatStyle(locale: localizer.locale)
        return date.formatted(date.timeIntervalSince(now) < 24 * 3600 ? style.hour().minute() : style.day().month(.abbreviated))
    }
}
