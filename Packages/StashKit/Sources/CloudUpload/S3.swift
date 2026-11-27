import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// S3 and S3-compatible (Cloudflare R2, Backblaze B2, Wasabi, …) configuration (I6, Dropover 5.0.3/5.4).
public struct S3Configuration: Codable, Equatable, Sendable {
    public enum Provider: String, Codable, CaseIterable, Sendable {
        case aws, compatible
        public var title: String { self == .aws ? "Amazon S3" : "S3-Compatible Provider" }
    }
    public enum ACL: String, Codable, CaseIterable, Sendable {
        case `private` = "private", publicRead = "public-read", none = ""
        public var title: String { switch self { case .private: "Private"; case .publicRead: "Public Read"; case .none: "Bucket Default" } }
    }

    public var provider: Provider = .aws
    public var bucket: String = ""
    public var region: String = "us-east-1"
    /// Full endpoint for compatible providers, e.g. `https://<account>.r2.cloudflarestorage.com/<bucket>`.
    public var endpoint: String = ""
    /// Public base URL for links, e.g. an R2 public bucket domain `https://files.example.com`.
    public var customDomain: String = ""
    /// Upload path template; tokens `{UUID}`, `{Filename}`, `{Date}`.
    public var pathTemplate: String = "Stash/{UUID}/{Filename}"
    public var acl: ACL = .none
    public var presign = true
    public var presignExpirySeconds = 7 * 24 * 3600
    /// Upload straight away with the last options instead of showing the sheet (5.0.3).
    public var skipSheet = false
    /// Access keys live in the Keychain, not here.
    public var accessKeyID: String = ""

    public init() {}

    /// The object key for a file: template tokens replaced, "Stash/" prefix trimmed of leading slashes.
    public func objectKey(for filename: String, uuid: UUID = UUID(), date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        var key = pathTemplate.replacingOccurrences(of: "{UUID}", with: uuid.uuidString)
            .replacingOccurrences(of: "{Filename}", with: filename)
            .replacingOccurrences(of: "{Date}", with: f.string(from: date))
        while key.hasPrefix("/") { key.removeFirst() }
        if !pathTemplate.contains("{Filename}") { key = (key.hasSuffix("/") || key.isEmpty ? key : key + "/") + filename }
        return key
    }

    /// The URL objects are written to (path-style for compatible endpoints, virtual-hosted for AWS).
    public func objectURL(key: String) -> URL? {
        let encodedKey = SigV4.encode(key, keepSlash: true)
        switch provider {
        case .aws:
            let host = region == "us-east-1" ? "\(bucket).s3.amazonaws.com" : "\(bucket).s3.\(region).amazonaws.com"
            return URL(string: "https://\(host)/\(encodedKey)")
        case .compatible:
            var base = endpoint.trimmingCharacters(in: .whitespaces)
            while base.hasSuffix("/") { base.removeLast() }
            guard !base.isEmpty else { return nil }
            return URL(string: "\(base)/\(encodedKey)")
        }
    }

    /// Link to share: the custom domain when set, else the object URL (presigned when chosen).
    public func shareURL(key: String, signer: SigV4?, date: Date = Date()) -> URL? {
        let domain = customDomain.trimmingCharacters(in: .whitespaces)
        if !domain.isEmpty {
            var base = domain.hasPrefix("http") ? domain : "https://\(domain)"
            while base.hasSuffix("/") { base.removeLast() }
            return URL(string: "\(base)/\(SigV4.encode(key, keepSlash: true))")
        }
        guard let url = objectURL(key: key) else { return nil }
        if presign, let signer { return signer.presign(url, expires: presignExpirySeconds, date: date) }
        return url
    }

    public func signer(secret: String) -> SigV4 {
        SigV4(accessKey: accessKeyID, secretKey: secret, region: region.isEmpty || region == "auto" ? (provider == .aws ? "us-east-1" : "auto") : region)
    }

    /// A signed PUT for uploading `body`.
    public func putRequest(key: String, body: Data, contentType: String, signer: SigV4, date: Date = Date()) -> URLRequest? {
        guard let url = objectURL(key: key) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.httpBody = body
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        if acl != .none { request.setValue(acl.rawValue, forHTTPHeaderField: "x-amz-acl") }
        signer.sign(&request, payloadHash: SHA256.hash(body).hex, date: date)
        return request
    }

    public func deleteRequest(key: String, signer: SigV4, date: Date = Date()) -> URLRequest? {
        guard let url = objectURL(key: key) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        signer.sign(&request, payloadHash: SHA256.hash(Data()).hex, date: date)
        return request
    }
}
