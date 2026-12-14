import CryptoKit
import Foundation

public struct S3Credentials: Sendable {
    public var accessKey: String
    public var secretKey: String
    public var sessionToken: String?

    public static func fromAWSProfile(_ profile: String = "default") -> S3Credentials? {
        let environment = ProcessInfo.processInfo.environment
        if let key = environment["AWS_ACCESS_KEY_ID"], let secret = environment["AWS_SECRET_ACCESS_KEY"] {
            return S3Credentials(accessKey: key, secretKey: secret, sessionToken: environment["AWS_SESSION_TOKEN"])
        }
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".aws/credentials")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let section = INIParser.parse(text)[profile] ?? [:]
        guard let key = section["aws_access_key_id"], let secret = section["aws_secret_access_key"] else { return nil }
        return S3Credentials(accessKey: key, secretKey: secret, sessionToken: section["aws_session_token"])
    }

    public static func regionFromAWSProfile(_ profile: String = "default") -> String? {
        let url = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".aws/config")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let sections = INIParser.parse(text)
        return (sections[profile == "default" ? "default" : "profile \(profile)"] ?? [:])["region"]
    }
}

enum INIParser {
    static func parse(_ text: String) -> [String: [String: String]] {
        var result: [String: [String: String]] = [:]
        var current = ""
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix(";") { continue }
            if line.hasPrefix("["), line.hasSuffix("]") {
                current = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                continue
            }
            guard let equals = line.firstIndex(of: "=") else { continue }
            result[current, default: [:]][line[..<equals].trimmingCharacters(in: .whitespaces)] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return result
    }
}

public struct S3Object: Sendable, Hashable, Identifiable {
    public var id: String { key }
    public let key: String
    public let size: Double
    public let modified: Date?
}

public struct S3Listing: Sendable {
    public let prefixes: [String]
    public let objects: [S3Object]
}

public struct S3Client: Sendable {
    public let bucket: String
    public let region: String
    public let endpoint: String?
    public let credentials: S3Credentials?
    private let session: URLSession

    public init(bucket: String, region: String, endpoint: String?, credentials: S3Credentials?) {
        self.bucket = bucket.trimmingCharacters(in: .whitespacesAndNewlines)
        let region = region.trimmingCharacters(in: .whitespacesAndNewlines)
        self.region = region.isEmpty ? "us-east-1" : region
        self.endpoint = endpoint.flatMap { $0.isEmpty ? nil : $0 }
        self.credentials = credentials
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        session = URLSession(configuration: configuration)
    }

    private func baseURL() throws -> URL {
        if let endpoint, let url = URL(string: endpoint) {
            return url.appendingPathComponent(bucket)
        }
        guard let url = URL(string: "https://\(bucket).s3.\(region).amazonaws.com"), url.host != nil else {
            throw KubeError.invalidURL("s3://\(bucket) (region \(region))")
        }
        return url
    }

    public func list(prefix: String, delimiter: String? = "/", maxKeys: Int = 1000) async throws -> S3Listing {
        var prefixes: [String] = []
        var objects: [S3Object] = []
        var token: String?
        repeat {
            var query = [("list-type", "2"), ("prefix", prefix), ("max-keys", String(maxKeys))]
            if let delimiter { query.append(("delimiter", delimiter)) }
            if let token { query.append(("continuation-token", token)) }
            let data = try await get(path: "/", query: query)
            let page = S3ListParser.parse(data)
            prefixes += page.prefixes
            objects += page.objects
            token = page.nextToken
        } while token != nil && objects.count + prefixes.count < 20_000
        return S3Listing(prefixes: prefixes, objects: objects)
    }

    func get(path: String, query: [(String, String)]) async throws -> Data {
        let base = try baseURL()
        let pairs: [(String, String)] = query.map { (Self.encode($0.0), Self.encode($0.1)) }
        let sorted = pairs.sorted { (lhs: (String, String), rhs: (String, String)) -> Bool in
            lhs.0 == rhs.0 ? lhs.1 < rhs.1 : lhs.0 < rhs.0
        }
        let encodedQuery = sorted.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        let basePath = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        components.percentEncodedPath = path == "/" ? (basePath.hasSuffix("/") ? basePath : basePath + "/") : basePath + path
        components.percentEncodedQuery = encodedQuery
        guard let url = components.url else { throw KubeError.invalidURL(base.absoluteString) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        if let credentials {
            sign(&request, credentials: credentials, canonicalQuery: encodedQuery)
        }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw KubeError.transport(error.localizedDescription)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let text = String(decoding: data, as: UTF8.self)
            let message = text.range(of: "<Message>").flatMap { start in text.range(of: "</Message>").map { String(text[start.upperBound..<$0.lowerBound]) } } ?? text.prefix(200).description
            throw KubeError.http(status: status, reason: "S3", message: message)
        }
        return data
    }

    private func sign(_ request: inout URLRequest, credentials: S3Credentials, canonicalQuery: String) {
        guard let url = request.url, let host = url.host else { return }
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = formatter.string(from: now)
        let dateStamp = String(amzDate.prefix(8))
        let payloadHash = SHA256.hash(data: Data()).hexString
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host
        var headers = ["host": hostHeader, "x-amz-content-sha256": payloadHash, "x-amz-date": amzDate]
        if let token = credentials.sessionToken { headers["x-amz-security-token"] = token }
        let signedHeaders = headers.keys.sorted().joined(separator: ";")
        let canonicalHeaders = headers.keys.sorted().map { "\($0):\(headers[$0]!)\n" }.joined()
        let canonicalPath = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        let canonicalRequest = ["GET", canonicalPath.isEmpty ? "/" : canonicalPath, canonicalQuery, canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let scope = "\(dateStamp)/\(region)/s3/aws4_request"
        let stringToSign = ["AWS4-HMAC-SHA256", amzDate, scope, SHA256.hash(data: Data(canonicalRequest.utf8)).hexString].joined(separator: "\n")
        var key = SymmetricKey(data: Data("AWS4\(credentials.secretKey)".utf8))
        for component in [dateStamp, region, "s3", "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(component.utf8), using: key)))
        }
        let signature = Data(HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: key)).hexString
        for (name, value) in headers where name != "host" {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue("AWS4-HMAC-SHA256 Credential=\(credentials.accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)", forHTTPHeaderField: "Authorization")
    }

    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

extension Sequence where Element == UInt8 {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}

extension Digest {
    var hexString: String { Array(makeIterator()).hexString }
}

final class S3ListParser: NSObject, XMLParserDelegate {
    private var prefixes: [String] = []
    private var objects: [S3Object] = []
    private var nextToken: String?
    private var text = ""
    private var inPrefixes = false
    private var inContents = false
    private var key = ""
    private var size = 0.0
    private var modified: Date?

    static func parse(_ data: Data) -> (prefixes: [String], objects: [S3Object], nextToken: String?) {
        let delegate = S3ListParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return (delegate.prefixes, delegate.objects, delegate.nextToken)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch elementName {
        case "CommonPrefixes": inPrefixes = true
        case "Contents":
            inContents = true
            key = ""
            size = 0
            modified = nil
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Prefix" where inPrefixes: prefixes.append(value)
        case "CommonPrefixes": inPrefixes = false
        case "Key" where inContents: key = value
        case "Size" where inContents: size = Double(value) ?? 0
        case "LastModified" where inContents: modified = KubeDate.parse(value)
        case "Contents":
            inContents = false
            objects.append(S3Object(key: key, size: size, modified: modified))
        case "NextContinuationToken": nextToken = value.isEmpty ? nil : value
        default: break
        }
        text = ""
    }
}
