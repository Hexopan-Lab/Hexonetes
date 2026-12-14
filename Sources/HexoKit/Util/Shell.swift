import Foundation

public struct ShellResult: Sendable {
    public let status: Int32
    public let stdout: Data
    public let stderr: Data

    public var output: String { String(decoding: stdout, as: UTF8.self) }
    public var errorOutput: String { String(decoding: stderr, as: UTF8.self) }
    public var succeeded: Bool { status == 0 }
}

public enum Shell {
    private static let extraPaths = [
        "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        "~/.docker/bin", "~/.rd/bin", "~/.local/bin", "~/bin", "~/.krew/bin", "~/go/bin",
        "~/google-cloud-sdk/bin", "/opt/homebrew/share/google-cloud-sdk/bin", "/usr/local/share/google-cloud-sdk/bin",
        "~/.orbstack/bin", "/Applications/Docker.app/Contents/Resources/bin",
    ].map { ($0 as NSString).expandingTildeInPath }

    public static let environment: [String: String] = {
        var env = ProcessInfo.processInfo.environment
        var paths = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        if let loginPath = loginShellPath() {
            paths.append(contentsOf: loginPath.split(separator: ":").map(String.init))
        }
        paths.append(contentsOf: extraPaths)
        var seen = Set<String>()
        env["PATH"] = paths.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        return env
    }()

    private static func loginShellPath() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        process.arguments = ["-l", "-c", "printf %s \"$PATH\""]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline {
            usleep(20_000)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return output.isEmpty ? nil : output
    }

    public static func which(_ command: String) -> String? {
        if command.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: command) ? command : nil
        }
        for directory in (environment["PATH"] ?? "").split(separator: ":") {
            let candidate = "\(directory)/\(command)"
            if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
        }
        return nil
    }

    public static func run(_ command: String, _ arguments: [String], input: Data? = nil, extraEnv: [String: String] = [:], directory: URL? = nil, timeout: TimeInterval = 60) async throws -> ShellResult {
        guard let executable = which(command) else {
            throw KubeError.tool("\(command) not found in PATH")
        }
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment.merging(extraEnv) { $1 }
            if let directory { process.currentDirectoryURL = directory }
            let stdout = Pipe()
            let stderr = Pipe()
            let stdin = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = input == nil ? FileHandle.nullDevice : stdin

            let collector = OutputCollector()
            stdout.fileHandleForReading.readabilityHandler = { handle in collector.appendOut(handle.availableData) }
            stderr.fileHandleForReading.readabilityHandler = { handle in collector.appendErr(handle.availableData) }

            process.terminationHandler = { process in
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                // Non-blocking: a child that outlives the command (an ssh ControlPersist master, a
                // plugin daemon) can hold the pipe open, and waiting for EOF would never return.
                collector.appendOut(drain(stdout.fileHandleForReading))
                collector.appendErr(drain(stderr.fileHandleForReading))
                if collector.timedOut {
                    collector.appendErr(Data("\(command) timed out after \(Int(timeout))s".utf8))
                }
                let (out, err) = collector.snapshot()
                continuation.resume(returning: ShellResult(status: process.terminationStatus, stdout: out, stderr: err))
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
                return
            }
            if let input {
                stdin.fileHandleForWriting.write(input)
                try? stdin.fileHandleForWriting.close()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning {
                    collector.markTimedOut()
                    process.terminate()
                }
            }
        }
    }

    /// Reads whatever is left in a pipe without waiting for the other end to close.
    static func drain(_ handle: FileHandle) -> Data {
        let descriptor = handle.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        if flags >= 0 { _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                data.append(chunk, count: count)
            } else if count < 0, errno == EINTR {
                continue
            } else {
                break
            }
        }
        return data
    }

    public static func stream(_ command: String, _ arguments: [String], directory: URL? = nil, extraEnv: [String: String] = [:]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            guard let executable = which(command) else {
                continuation.finish(throwing: KubeError.tool("\(command) not found in PATH"))
                return
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment.merging(extraEnv) { $1 }
            if let directory { process.currentDirectoryURL = directory }
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            process.standardInput = FileHandle.nullDevice
            let buffer = LineBuffer()
            pipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { return }
                for line in buffer.append(data) { continuation.yield(line) }
            }
            process.terminationHandler = { process in
                pipe.fileHandleForReading.readabilityHandler = nil
                // The last lines (usually the summary or the error) can still be in the pipe.
                for line in buffer.append(drain(pipe.fileHandleForReading)) { continuation.yield(line) }
                if let rest = buffer.flush() { continuation.yield(rest) }
                if process.terminationStatus == 0 || process.terminationReason == .uncaughtSignal {
                    continuation.finish()
                } else {
                    continuation.finish(throwing: KubeError.tool("\(command) exited with status \(process.terminationStatus)"))
                }
            }
            continuation.onTermination = { _ in
                if process.isRunning { process.terminate() }
            }
            do {
                try process.run()
            } catch {
                continuation.finish(throwing: error)
            }
        }
    }
}

final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var out = Data()
    private var err = Data()

    func appendOut(_ data: Data) { lock.withLock { out.append(data) } }
    func appendErr(_ data: Data) { lock.withLock { err.append(data) } }
    func snapshot() -> (Data, Data) { lock.withLock { (out, err) } }

    private var didTimeOut = false
    var timedOut: Bool { lock.withLock { didTimeOut } }
    func markTimedOut() { lock.withLock { didTimeOut = true } }
}

public final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()

    public init() {}

    public func append(_ data: Data) -> [String] {
        lock.withLock {
            pending.append(data)
            var lines: [String] = []
            while let newline = pending.firstIndex(of: 0x0A) {
                let line = pending[pending.startIndex..<newline]
                lines.append(String(decoding: line, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "\r")))
                pending.removeSubrange(pending.startIndex...newline)
            }
            return lines
        }
    }

    public func flush() -> String? {
        lock.withLock {
            defer { pending.removeAll() }
            return pending.isEmpty ? nil : String(decoding: pending, as: UTF8.self)
        }
    }
}
