import Foundation
import SQLite3

/// The desktop app owns the connection to its app-server. Only event names, times and the
/// process number are needed from its local diagnostics. Never select the log text.
public struct CodexSignal: Sendable, Equatable {
    enum Kind: String, CaseIterable {
        case waiting = "thread/status/changed"
        case automatic = "item/autoApprovalReview/started"
        case resolved = "serverRequest/resolved"
        case started = "turn/started"
        case ended = "turn/completed"
    }

    let process: Int32
    let kind: Kind
    let time: Double

    private static let query: String = {
        let cases = Kind.allCases.map {
            "WHEN feedback_log_body GLOB 'app-server event: \($0.rawValue) *' THEN '\($0.rawValue)'"
        }.joined(separator: "\n")
        return """
            SELECT ts, ts_nanos, CASE \(cases) END AS event
            FROM logs
            WHERE ts >= ? AND process_uuid GLOB ('pid:' || ? || ':*')
              AND target = 'codex_app_server::outgoing_message' AND event IS NOT NULL
            ORDER BY ts, ts_nanos, id
            """
    }()

    public static func recent(in folder: URL, processes: Set<Int32>, at now: Double) -> [Self] {
        let file = folder.appending(path: "logs_2.sqlite")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file.path(percentEncoded: false), &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK else { return [] }
        var result: [Self] = []
        for process in processes {
            sqlite3_reset(statement)
            sqlite3_bind_int64(statement, 1, Int64(now - CodexApproval.patience - 2))
            sqlite3_bind_int(statement, 2, process)
            var events: [Self] = []
            while sqlite3_step(statement) == SQLITE_ROW {
                guard let name = sqlite3_column_text(statement, 2), let kind = Kind(rawValue: String(cString: name)) else { continue }
                let time = sqlite3_column_double(statement, 0) + sqlite3_column_double(statement, 1) / 1e9
                events.append(Self(process: process, kind: kind, time: time))
            }
            // A change of status also precedes each turn boundary and follows an answer.
            // Leave the newest rows for the next read so that their neighbours can arrive.
            for (i, event) in events.enumerated() where event.time >= now - CodexApproval.patience - 1 && event.time <= now - 0.1 {
                switch event.kind {
                case .started, .ended: continue
                case .waiting:
                    if i > 0, events[i - 1].kind == .resolved, event.time - events[i - 1].time < 0.1 { continue }
                    if i + 1 < events.count, [.started, .ended].contains(events[i + 1].kind), events[i + 1].time - event.time < 0.1 { continue }
                case .automatic, .resolved: break
                }
                result.append(event)
            }
        }
        return result
    }
}
