import CryptoKit
import Foundation
import SQLite3

public final class SecretStore: @unchecked Sendable {
    public static let shared = SecretStore(directory: KubeConfigStore.defaultDirectory)

    private let lock = NSLock()
    private let databaseURL: URL
    private let keyURL: URL
    private var database: OpaquePointer?
    private var key: SymmetricKey?

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        databaseURL = directory.appendingPathComponent("hexonetes.db")
        keyURL = directory.appendingPathComponent("secret.key")
    }

    deinit {
        sqlite3_close(database)
    }

    public func set(_ secret: String?, for account: String) {
        lock.withLock {
            guard let database = open() else { return }
            guard let secret, !secret.isEmpty else {
                execute(database, "DELETE FROM secrets WHERE account = ?", [account])
                return
            }
            guard let sealed = try? AES.GCM.seal(Data(secret.utf8), using: symmetricKey()).combined else { return }
            execute(database, "INSERT INTO secrets (account, value, updated_at) VALUES (?, ?, ?) ON CONFLICT(account) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at", [account, sealed, Date().timeIntervalSince1970])
        }
    }

    public func get(_ account: String) -> String? {
        lock.withLock {
            guard let database = open() else { return nil }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, "SELECT value FROM secrets WHERE account = ?", -1, &statement, nil) == SQLITE_OK else { return nil }
            defer { sqlite3_finalize(statement) }
            sqlite3_bind_text(statement, 1, account, -1, Self.transient)
            guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
            guard let box = try? AES.GCM.SealedBox(combined: data), let plain = try? AES.GCM.open(box, using: symmetricKey()) else { return nil }
            return String(data: plain, encoding: .utf8)
        }
    }

    public func accounts() -> [String] {
        lock.withLock {
            guard let database = open() else { return [] }
            var statement: OpaquePointer?
            guard sqlite3_prepare_v2(database, "SELECT account FROM secrets ORDER BY account", -1, &statement, nil) == SQLITE_OK else { return [] }
            defer { sqlite3_finalize(statement) }
            var result: [String] = []
            while sqlite3_step(statement) == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) {
                result.append(String(cString: text))
            }
            return result
        }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func open() -> OpaquePointer? {
        if let database { return database }
        var handle: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            return nil
        }
        sqlite3_exec(handle, "PRAGMA journal_mode=WAL; CREATE TABLE IF NOT EXISTS secrets (account TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL, updated_at REAL NOT NULL);", nil, nil, nil)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: databaseURL.path)
        database = handle
        return handle
    }

    private func symmetricKey() throws -> SymmetricKey {
        if let key { return key }
        if let data = try? Data(contentsOf: keyURL), data.count == 32 {
            let loaded = SymmetricKey(data: data)
            key = loaded
            return loaded
        }
        let generated = SymmetricKey(size: .bits256)
        try generated.withUnsafeBytes { Data($0) }.write(to: keyURL, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
        key = generated
        return generated
    }

    private func execute(_ database: OpaquePointer, _ sql: String, _ values: [Any]) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case let text as String: sqlite3_bind_text(statement, position, text, -1, Self.transient)
            case let data as Data: _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32(data.count), Self.transient) }
            case let number as Double: sqlite3_bind_double(statement, position, number)
            default: sqlite3_bind_null(statement, position)
            }
        }
        sqlite3_step(statement)
    }
}
