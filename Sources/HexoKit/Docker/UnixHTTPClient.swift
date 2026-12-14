import Foundation

public struct UnixHTTPResponse: Sendable {
    public let status: Int
    public let headers: [String: String]
    public let body: Data
}

public final class UnixHTTPClient: Sendable {
    public let socketPath: String

    public init(socketPath: String) {
        self.socketPath = socketPath
    }

    public static func isSocket(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
    }

    public func request(method: String, path: String, body: Data? = nil, contentType: String = "application/json", timeout: TimeInterval = 30) async throws -> UnixHTTPResponse {
        let socketPath = socketPath
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let fd = try Self.connect(socketPath, timeout: timeout)
                    defer { close(fd) }
                    try Self.writeRequest(fd: fd, method: method, path: path, body: body, contentType: contentType)
                    var raw = Data()
                    var buffer = [UInt8](repeating: 0, count: 65_536)
                    while true {
                        let count = read(fd, &buffer, buffer.count)
                        if count < 0 {
                            if errno == EINTR { continue }
                            throw KubeError.transport("socket read failed: \(String(cString: strerror(errno)))")
                        }
                        if count == 0 { break }
                        raw.append(buffer, count: count)
                    }
                    continuation.resume(returning: try Self.parse(raw))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func stream(path: String, method: String = "GET") -> AsyncThrowingStream<Data, Error> {
        let socketPath = socketPath
        return AsyncThrowingStream { continuation in
            let state = StreamState()
            DispatchQueue.global(qos: .utility).async {
                do {
                    let fd = try Self.connect(socketPath, timeout: 0)
                    state.setFD(fd)
                    defer { state.closeFD() }
                    try Self.writeRequest(fd: fd, method: method, path: path, body: nil, contentType: "application/json")
                    var pending = Data()
                    var headersParsed = false
                    var chunked = false
                    var decoder = ChunkDecoder()
                    var buffer = [UInt8](repeating: 0, count: 32_768)
                    while !state.isCancelled {
                        let count = read(fd, &buffer, buffer.count)
                        if count < 0 {
                            if errno == EINTR { continue }
                            break
                        }
                        if count == 0 { break }
                        pending.append(buffer, count: count)
                        if !headersParsed {
                            guard let range = pending.range(of: Data("\r\n\r\n".utf8)) else { continue }
                            let head = String(decoding: pending[pending.startIndex..<range.lowerBound], as: UTF8.self)
                            let lines = head.components(separatedBy: "\r\n")
                            let status = Int(lines.first?.split(separator: " ").dropFirst().first ?? "") ?? 0
                            chunked = lines.contains { $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked") }
                            pending.removeSubrange(pending.startIndex..<range.upperBound)
                            headersParsed = true
                            if !(200..<300).contains(status) {
                                throw KubeError.http(status: status, reason: "Docker", message: String(decoding: pending, as: UTF8.self))
                            }
                        }
                        let payload = chunked ? decoder.feed(pending) : pending
                        pending.removeAll(keepingCapacity: true)
                        if !payload.isEmpty { continuation.yield(payload) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in state.cancel() }
        }
    }

    private static func connect(_ path: String, timeout: TimeInterval) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw KubeError.transport("socket() failed") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let maxLength = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < maxLength else {
            close(fd)
            throw KubeError.transport("socket path too long: \(path)")
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: maxLength) { destination in
                _ = path.withCString { strncpy(destination, $0, maxLength) }
            }
        }
        if timeout > 0 {
            var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let message = String(cString: strerror(errno))
            close(fd)
            throw KubeError.transport("cannot connect to \(path): \(message)")
        }
        return fd
    }

    private static func writeRequest(fd: Int32, method: String, path: String, body: Data?, contentType: String) throws {
        var head = "\(method) \(path) HTTP/1.1\r\nHost: docker\r\nUser-Agent: hexonetes\r\nAccept: application/json\r\nConnection: close\r\n"
        if let body {
            head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
        } else if method == "POST" {
            head += "Content-Length: 0\r\n"
        }
        head += "\r\n"
        var payload = Data(head.utf8)
        if let body { payload.append(body) }
        try payload.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw KubeError.transport("socket write failed")
                }
                offset += written
            }
        }
    }

    static func parse(_ raw: Data) throws -> UnixHTTPResponse {
        guard let range = raw.range(of: Data("\r\n\r\n".utf8)) else {
            throw KubeError.transport("malformed HTTP response")
        }
        let head = String(decoding: raw[raw.startIndex..<range.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let status = Int(lines.first?.split(separator: " ").dropFirst().first ?? "") ?? 0
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        var body = Data(raw[range.upperBound...])
        if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
            var decoder = ChunkDecoder()
            body = decoder.feed(body)
        }
        return UnixHTTPResponse(status: status, headers: headers, body: body)
    }
}

final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func setFD(_ value: Int32) { lock.withLock { fd = value } }

    func cancel() {
        lock.withLock {
            cancelled = true
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
    }

    func closeFD() {
        lock.withLock {
            if fd >= 0 { close(fd) }
            fd = -1
        }
    }
}

struct ChunkDecoder {
    private var buffer = Data()
    private var remaining = 0
    private var expectingTrailer = false

    mutating func feed(_ data: Data) -> Data {
        buffer.append(data)
        var output = Data()
        while true {
            if remaining > 0 {
                let take = min(remaining, buffer.count)
                if take == 0 { break }
                output.append(buffer.prefix(take))
                buffer.removeFirst(take)
                remaining -= take
                if remaining == 0 { expectingTrailer = true }
                continue
            }
            if expectingTrailer {
                guard buffer.count >= 2 else { break }
                buffer.removeFirst(2)
                expectingTrailer = false
                continue
            }
            guard let lineEnd = buffer.range(of: Data("\r\n".utf8)) else { break }
            let sizeLine = String(decoding: buffer[buffer.startIndex..<lineEnd.lowerBound], as: UTF8.self)
            let size = Int(sizeLine.split(separator: ";").first ?? "", radix: 16) ?? 0
            buffer.removeSubrange(buffer.startIndex..<lineEnd.upperBound)
            if size == 0 {
                buffer.removeAll()
                break
            }
            remaining = size
        }
        return output
    }
}
