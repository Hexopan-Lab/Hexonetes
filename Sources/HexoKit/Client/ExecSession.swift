import Foundation

public enum ExecOutput: Sendable {
    case stdout(String)
    case stderr(String)
    case status(String)
    case closed
}

public final class ExecSession: @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    public let output: AsyncStream<ExecOutput>
    private let continuation: AsyncStream<ExecOutput>.Continuation

    private init(task: URLSessionWebSocketTask) {
        self.task = task
        (output, continuation) = AsyncStream.makeStream(of: ExecOutput.self, bufferingPolicy: .unbounded)
        receive()
    }

    public static func open(client: KubeClient, pod: String, namespace: String, container: String?, command: [String], tty: Bool = true) async throws -> ExecSession {
        var query = command.map { URLQueryItem(name: "command", value: $0) }
        query += [
            URLQueryItem(name: "stdin", value: "true"),
            URLQueryItem(name: "stdout", value: "true"),
            URLQueryItem(name: "stderr", value: tty ? "false" : "true"),
            URLQueryItem(name: "tty", value: tty ? "true" : "false"),
        ]
        if let container { query.append(URLQueryItem(name: "container", value: container)) }
        let task = try await client.webSocket(
            path: ResourceKind.pod.objectPath(name: pod, namespace: namespace) + "/exec",
            query: query,
            protocols: ["v5.channel.k8s.io", "v4.channel.k8s.io", "channel.k8s.io"]
        )
        return ExecSession(task: task)
    }

    private func receive() {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                continuation.yield(.status("Connection closed: \(error.localizedDescription)"))
                continuation.yield(.closed)
                continuation.finish()
            case .success(let message):
                handle(message)
                receive()
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .data(let payload): data = payload
        case .string(let text): data = Data(text.utf8)
        @unknown default: return
        }
        guard let channel = data.first else { return }
        let text = String(decoding: data.dropFirst(), as: UTF8.self)
        switch channel {
        case 1: continuation.yield(.stdout(text))
        case 2: continuation.yield(.stderr(text))
        case 3:
            if let json = try? JSONValue.parse(Data(text.utf8)) {
                let status = json["status"]?.string ?? ""
                let message = json["message"]?.string ?? ""
                continuation.yield(.status(status == "Success" ? "Process exited" : "\(status) \(message)"))
            } else if !text.isEmpty {
                continuation.yield(.status(text))
            }
        default: break
        }
    }

    public func send(_ text: String) {
        var payload = Data([0])
        payload.append(Data(text.utf8))
        task.send(.data(payload)) { _ in }
    }

    public func resize(columns: Int, rows: Int) {
        var payload = Data([4])
        payload.append(Data("{\"Width\":\(columns),\"Height\":\(rows)}".utf8))
        task.send(.data(payload)) { _ in }
    }

    public func close() {
        task.cancel(with: .normalClosure, reason: nil)
        continuation.finish()
    }
}
