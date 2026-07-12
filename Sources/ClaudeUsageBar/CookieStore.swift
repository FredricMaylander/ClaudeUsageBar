import Foundation
import SQLite3

struct ClaudeCookies {
    var sessionKey: String?
    var orgId: String?
}

enum CookieStoreError: LocalizedError {
    case dbMissing
    case dbOpenFailed
    case queryFailed

    var errorDescription: String? {
        switch self {
        case .dbMissing:     return "Claude desktop app not found. Install and sign in first."
        case .dbOpenFailed:  return "Could not open Claude's cookies database."
        case .queryFailed:   return "Could not read cookies from Claude."
        }
    }
}

enum CookieStore {
    static var cookiesDBPath: String {
        (NSHomeDirectory() as NSString)
            .appendingPathComponent("Library/Application Support/Claude/Cookies")
    }

    /// Copy the Cookies DB (+ WAL/SHM) to a temp file and read read-only,
    /// so we never contend with the running Claude app.
    static func readClaudeCookies() throws -> ClaudeCookies {
        let src = cookiesDBPath
        guard FileManager.default.fileExists(atPath: src) else {
            throw CookieStoreError.dbMissing
        }

        let tmpBase = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("claude-usage-\(UUID().uuidString).db")
        try? FileManager.default.removeItem(atPath: tmpBase)
        do {
            try FileManager.default.copyItem(atPath: src, toPath: tmpBase)
        } catch {
            throw CookieStoreError.dbOpenFailed
        }
        for ext in ["-wal", "-shm"] {
            let from = src + ext
            if FileManager.default.fileExists(atPath: from) {
                try? FileManager.default.copyItem(atPath: from, toPath: tmpBase + ext)
            }
        }
        defer {
            for ext in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(atPath: tmpBase + ext)
            }
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpBase, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            if let db = db { sqlite3_close(db) }
            throw CookieStoreError.dbOpenFailed
        }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT name, value, encrypted_value
        FROM cookies
        WHERE host_key LIKE '%claude.ai'
          AND name IN ('sessionKey', 'lastActiveOrg');
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw CookieStoreError.queryFailed
        }
        defer { sqlite3_finalize(stmt) }

        var result = ClaudeCookies()

        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cName = sqlite3_column_text(stmt, 0) else { continue }
            let name = String(cString: cName)

            let plaintext: String = {
                if let p = sqlite3_column_text(stmt, 1) {
                    return String(cString: p)
                }
                return ""
            }()

            var encBytes = Data()
            if let blob = sqlite3_column_blob(stmt, 2) {
                let len = Int(sqlite3_column_bytes(stmt, 2))
                encBytes = Data(bytes: blob, count: len)
            }

            var value = plaintext
            if value.isEmpty && !encBytes.isEmpty {
                do {
                    value = try CookieDecryptor.decrypt(encBytes)
                } catch {
                    Diag.log("decrypt failed for '\(name)': \(error.localizedDescription)")
                    value = ""
                }
            }

            // Cookie values may be URL-encoded or quoted.
            value = value.removingPercentEncoding ?? value
            if value.hasPrefix("\"") && value.hasSuffix("\"") && value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }

            switch name {
            case "sessionKey":    result.sessionKey = value
            case "lastActiveOrg":
                // lastActiveOrg may contain extra metadata; extract a UUID if present.
                result.orgId = Self.extractUUID(from: value) ?? value
            default: break
            }
        }

        Diag.log("cookies read: sessionKey=\(result.sessionKey?.isEmpty == false ? "present" : "empty"), orgId=\(result.orgId?.isEmpty == false ? "present" : "empty")")
        return result
    }

    private static func extractUUID(from s: String) -> String? {
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        guard let m = re.firstMatch(in: s, range: range),
              let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }
}
