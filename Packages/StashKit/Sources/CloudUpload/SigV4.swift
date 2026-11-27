import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// AWS Signature Version 4 for S3 and S3-compatible providers (I6).
public struct SigV4: Sendable {
    public var accessKey: String
    public var secretKey: String
    public var region: String
    public var service = "s3"

    public init(accessKey: String, secretKey: String, region: String) {
        self.accessKey = accessKey
        self.secretKey = secretKey
        self.region = region
    }

    static func amzDate(_ date: Date) -> (stamp: String, day: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = f.string(from: date)
        return (stamp, String(stamp.prefix(8)))
    }

    /// RFC 3986 encoding as SigV4 wants it (slashes kept in paths).
    public static func encode(_ s: String, keepSlash: Bool) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        if keepSlash { allowed.insert("/") }
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    func signingKey(day: String) -> Data {
        let kDate = SHA256.hmac(key: Data("AWS4\(secretKey)".utf8), message: Data(day.utf8))
        let kRegion = SHA256.hmac(key: kDate, message: Data(region.utf8))
        let kService = SHA256.hmac(key: kRegion, message: Data(service.utf8))
        return SHA256.hmac(key: kService, message: Data("aws4_request".utf8))
    }

    static func canonicalQuery(_ items: [URLQueryItem]) -> String {
        items.map { (encode($0.name, keepSlash: false), encode($0.value ?? "", keepSlash: false)) }
            .sorted { $0 < $1 }
            .map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }

    /// Signs a request in place with the Authorization header.
    public func sign(_ request: inout URLRequest, payloadHash: String, date: Date = Date()) {
        guard let url = request.url, let host = url.host() else { return }
        let (stamp, day) = Self.amzDate(date)
        request.setValue(stamp, forHTTPHeaderField: "x-amz-date")
        request.setValue(payloadHash, forHTTPHeaderField: "x-amz-content-sha256")
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host
        var headers: [String: String] = ["host": hostHeader]
        for (k, v) in request.allHTTPHeaderFields ?? [:] {
            let key = k.lowercased()
            if key == "host" || key.hasPrefix("x-amz-") || key == "content-type" || key == "content-md5" { headers[key] = v.trimmingCharacters(in: .whitespaces) }
        }
        let signed = headers.keys.sorted()
        let canonicalHeaders = signed.map { "\($0):\(headers[$0]!)\n" }.joined()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let canonical = [
            request.httpMethod ?? "GET",
            Self.encode(url.path(percentEncoded: false).isEmpty ? "/" : url.path(percentEncoded: false), keepSlash: true),
            Self.canonicalQuery(query),
            canonicalHeaders,
            signed.joined(separator: ";"),
            payloadHash,
        ].joined(separator: "\n")
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let toSign = "AWS4-HMAC-SHA256\n\(stamp)\n\(scope)\n\(SHA256.hash(Data(canonical.utf8)).hex)"
        let signature = SHA256.hmac(key: signingKey(day: day), message: Data(toSign.utf8)).hex
        request.setValue("AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope), SignedHeaders=\(signed.joined(separator: ";")), Signature=\(signature)",
                         forHTTPHeaderField: "Authorization")
    }

    /// A presigned GET URL valid for `expires` seconds (max 7 days).
    public func presign(_ url: URL, expires: Int, date: Date = Date()) -> URL {
        let (stamp, day) = Self.amzDate(date)
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let host = url.port.map { "\(url.host()!):\($0)" } ?? url.host()!
        var items = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []) + [
            URLQueryItem(name: "X-Amz-Algorithm", value: "AWS4-HMAC-SHA256"),
            URLQueryItem(name: "X-Amz-Credential", value: "\(accessKey)/\(scope)"),
            URLQueryItem(name: "X-Amz-Date", value: stamp),
            URLQueryItem(name: "X-Amz-Expires", value: String(min(max(expires, 1), 604_800))),
            URLQueryItem(name: "X-Amz-SignedHeaders", value: "host"),
        ]
        let canonical = ["GET", Self.encode(url.path(percentEncoded: false), keepSlash: true), Self.canonicalQuery(items),
                         "host:\(host)\n", "host", "UNSIGNED-PAYLOAD"].joined(separator: "\n")
        let toSign = "AWS4-HMAC-SHA256\n\(stamp)\n\(scope)\n\(SHA256.hash(Data(canonical.utf8)).hex)"
        let signature = SHA256.hmac(key: signingKey(day: day), message: Data(toSign.utf8)).hex
        items.append(URLQueryItem(name: "X-Amz-Signature", value: signature))
        var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        c.percentEncodedQuery = items.map { "\(Self.encode($0.name, keepSlash: false))=\(Self.encode($0.value ?? "", keepSlash: false))" }.joined(separator: "&")
        return c.url!
    }
}
