import Foundation
import SQLite3
import Testing
@testable import LiveNotchCore

struct CodexSignalTests {
    @Test func onlyApprovalSignalsForTheRightProcessSurviveABatchedWrite() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let file = folder.appending(path: "logs_2.sqlite")
        #expect(CodexSignal.recent(in: folder, processes: [42], at: 110).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        try #require(sqlite3_open(file.path(percentEncoded: false), &db) == SQLITE_OK)
        try #require(sqlite3_exec(db, """
            CREATE TABLE logs(id INTEGER PRIMARY KEY, ts INTEGER, ts_nanos INTEGER, process_uuid TEXT,
                target TEXT DEFAULT 'codex_app_server::outgoing_message', feedback_log_body TEXT);
            INSERT INTO logs(ts, ts_nanos, process_uuid, feedback_log_body) VALUES
                (40, 0, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (100, 0, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (100, 100000, 'pid:42:a', 'app-server event: turn/started targeted_connections=1'),
                (100, 200000, 'pid:42:a', 'app-server event: item/autoApprovalReview/started targeted_connections=1'),
                (101, 0, 'pid:420:b', 'app-server event: thread/status/changed targeted_connections=0'),
                (101, 0, 'pid:42:a', 'app-server event: item/started targeted_connections=1'),
                (101, 1000000, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (102, 0, 'pid:42:a', 'app-server event: serverRequest/resolved targeted_connections=1'),
                (102, 100000, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (102, 1200000, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (105, 0, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0'),
                (105, 100000, 'pid:42:a', 'app-server event: turn/completed targeted_connections=1'),
                (110, 0, 'pid:42:a', 'app-server event: thread/status/changed targeted_connections=0');
            """, nil, nil, nil) == SQLITE_OK)
        let events = CodexSignal.recent(in: folder, processes: [42], at: 110)
        #expect(events.map(\.kind) == [.automatic, .waiting, .resolved, .waiting])
        #expect(events.map(\.time) == [100.0002, 101.001, 102, 102.0012])
    }
}
