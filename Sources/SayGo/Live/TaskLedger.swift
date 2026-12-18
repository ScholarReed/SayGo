import Foundation
import SQLite3

/// 只读查看 Skydive 的任务状态。步骤正文由它加密保存，我不读取也不解密。
struct TaskLedger: Sendable {
    struct Row: Equatable, Sendable {
        let state: String
        let reason: String?
        var ended: Bool { state == "done" || state == "failed" || state == "cancelled" }
    }

    private let root: URL
    init(
        root: URL = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/com.openai.sky.dive/Tasks")
    ) { self.root = root }

    private var database: URL? {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        func changed(_ file: URL) -> Date {
            ["", "-wal"].compactMap {
                try? FileManager.default.attributesOfItem(atPath: file.path + $0)[.modificationDate] as? Date
            }.max() ?? .distantPast
        }
        return folders.map { $0.appending(path: "primary.sqlite3") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .max { changed($0) < changed($1) }
    }

    /// 用完整原文和提交时间对应任务，同样的指令取最近一次。
    func find(_ text: String, since: Date) -> Row? {
        guard let database, !text.isEmpty else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            return nil
        }
        sqlite3_busy_timeout(db, 60)
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard
            sqlite3_prepare_v2(db, "SELECT record FROM tasks ORDER BY id DESC LIMIT 12", -1, &statement, nil) == SQLITE_OK
        else { return nil }
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(statement, 0) else { continue }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            guard let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let request = record["request"] as? String, let state = record["state"] as? String,
                let created = record["created"] as? Double, created >= since.timeIntervalSince1970 - 2
            else { continue }
            if request.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                return Row(state: state, reason: record["reason"] as? String)
            }
        }
        return nil
    }
}
