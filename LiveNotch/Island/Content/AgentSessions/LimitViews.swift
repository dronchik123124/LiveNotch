import LiveNotchCore
import SwiftUI

/// The limits of one program in one line under the sessions.
struct LimitLine: View {
    let program: AgentProgram
    let limits: AgentLimits

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: program.shortName).frame(width: 40, alignment: .leading)
            if let hours = limits.hours { LimitMeter(title: "5 h", window: hours) }
            if let week = limits.week { LimitMeter(title: "Week", window: week) }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.white.opacity(0.5))
        .lineLimit(1)
        .frame(height: IslandLayout.limitHeight)
        .accessibilityElement(children: .combine)
    }
}

private struct LimitMeter: View {
    let title: LocalizedStringResource
    let window: AgentLimits.Window

    var body: some View {
        HStack(spacing: 6) {
            LText(title).fixedSize()
            LimitBar(window: window, plain: .white.opacity(0.75)).frame(height: 4)
            Text(verbatim: "\(window.used)%").monospacedDigit().foregroundStyle(window.tint ?? .white.opacity(0.75))
                // The bars of both programs should end at the same place
                .frame(width: 34, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
    }
}

struct LimitBar: View {
    let window: AgentLimits.Window
    let plain: Color

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.primary.opacity(0.15)).overlay(alignment: .leading) {
                Capsule()
                    .fill(window.tint ?? plain)
                    // Something used should not look like nothing
                    .frame(width: window.used == 0 ? 0 : max(space.size.height, space.size.width * Double(window.used) / 100))
            }
        }
        .accessibilityHidden(true)
    }
}

extension AgentLimits.Window {
    /// Nothing while there is enough left.
    var tint: Color? {
        switch used {
        case 90...: Color(red: 1, green: 0.42, blue: 0.38)
        case 75...: .orange
        default: nil
        }
    }
}
