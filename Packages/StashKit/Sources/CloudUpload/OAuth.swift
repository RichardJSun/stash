import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// OAuth 2 authorization-code flow with PKCE for Dropbox, Google Drive and OneDrive (I3–I5), using
/// each user's own registered client ID and a loopback redirect (http://127.0.0.1:<port>/callback).
public struct OAuthProvider: Sendable, Equatable {
    public var name: String
    public var authorizeURL: String
    public var tokenURL: String
    public var scopes: [String]
    public var extraAuthorizeParams: [String: String]

    public static let dropbox = OAuthProvider(name: "Dropbox", authorizeURL: "https://www.dropbox.com/oauth2/authorize",
                                              tokenURL: "https://api.dropboxapi.com/oauth2/token", scopes: [],
                                              extraAuthorizeParams: ["token_access_type": "offline"])
    public static let googleDrive = OAuthProvider(name: "Google Drive", authorizeURL: "https://accounts.google.com/o/oauth2/v2/auth",
                                                  tokenURL: "https://oauth2.googleapis.com/token",
                                                  scopes: ["https://www.googleapis.com/auth/drive.file"],
                                                  extraAuthorizeParams: ["access_type": "offline", "prompt": "consent"])
    public static let oneDrive = OAuthProvider(name: "OneDrive", authorizeURL: "https://login.microsoftonline.com/consumers/oauth2/v2.0/authorize",
                                               tokenURL: "https://login.microsoftonline.com/consumers/oauth2/v2.0/token",
                                               scopes: ["Files.ReadWrite.AppFolder", "offline_access"], extraAuthorizeParams: [:])

    public static func forProvider(_ p: CloudProvider) -> OAuthProvider? {
        switch p { case .dropbox: .dropbox; case .googleDrive: .googleDrive; case .oneDrive: .oneDrive; default: nil }
    }
}

public struct PKCE: Sendable, Equatable {
    public let verifier: String
    public let challenge: String
    public let state: String

    public init(verifier: String? = nil, state: String? = nil) {
        let v = verifier ?? PKCE.randomString(64)
        self.verifier = v
        challenge = PKCE.base64url(SHA256.hash(Data(v.utf8)))
        self.state = state ?? PKCE.randomString(24)
    }

    static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public func authorizationURL(for provider: OAuthProvider, clientID: String, redirectURI: String) -> URL {
        var c = URLComponents(string: provider.authorizeURL)!
        var items = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        if !provider.scopes.isEmpty { items.append(URLQueryItem(name: "scope", value: provider.scopes.joined(separator: " "))) }
        items += provider.extraAuthorizeParams.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        c.queryItems = items
        return c.url!
    }
}

public struct OAuthTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?

    public init(accessToken: String, refreshToken: String? = nil, expiresAt: Date? = nil) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
    }

    public func isExpired(now: Date = Date()) -> Bool { expiresAt.map { $0.addingTimeInterval(-60) < now } ?? false }

    static func parse(_ object: [String: Any], previousRefresh: String?, now: Date = Date()) throws -> OAuthTokens {
        guard let access = object["access_token"] as? String else { throw CloudError.missingField("access_token") }
        let expires = (object["expires_in"] as? Double ?? (object["expires_in"] as? Int).map(Double.init)).map { now.addingTimeInterval($0) }
        return OAuthTokens(accessToken: access, refreshToken: object["refresh_token"] as? String ?? previousRefresh, expiresAt: expires)
    }
}

public enum OAuthClient {
    static func formRequest(_ url: String, _ fields: [String: String]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(fields.sorted { $0.key < $1.key }
            .map { "\($0.key)=\(SigV4.encode($0.value, keepSlash: false))" }.joined(separator: "&").utf8)
        return r
    }

    public static func exchange(code: String, pkce: PKCE, provider: OAuthProvider, clientID: String, redirectURI: String,
                                transport: HTTPTransport = URLSessionTransport()) async throws -> OAuthTokens {
        let r = formRequest(provider.tokenURL, ["grant_type": "authorization_code", "code": code, "client_id": clientID,
                                                "redirect_uri": redirectURI, "code_verifier": pkce.verifier])
        return try OAuthTokens.parse(check(await transport.send(r)), previousRefresh: nil)
    }

    public static func refresh(_ tokens: OAuthTokens, provider: OAuthProvider, clientID: String,
                               transport: HTTPTransport = URLSessionTransport()) async throws -> OAuthTokens {
        guard let refresh = tokens.refreshToken else { throw CloudError.notConfigured(provider.name) }
        let r = formRequest(provider.tokenURL, ["grant_type": "refresh_token", "refresh_token": refresh, "client_id": clientID])
        return try OAuthTokens.parse(check(await transport.send(r)), previousRefresh: refresh)
    }

    /// Parses `GET /callback?code=…&state=…` from the loopback redirect.
    public static func code(fromCallbackPath path: String, expectedState: String) -> String? {
        guard let c = URLComponents(string: "http://localhost\(path)"), c.path == "/callback" else { return nil }
        let items = c.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == expectedState else { return nil }
        return items.first { $0.name == "code" }?.value
    }
}

/// Per-provider settings (no secrets: tokens live in the Keychain).
public struct CloudSettings: Codable, Equatable, Sendable {
    public var enabled: Set<CloudProvider> = []
    public var s3 = S3Configuration()
    public var imgurClientID = ""
    public var dropboxClientID = ""
    public var googleClientID = ""
    public var oneDriveClientID = ""
    public var history = UploadHistory()
    public init() {}

    public func clientID(for provider: CloudProvider) -> String {
        switch provider {
        case .dropbox: dropboxClientID
        case .googleDrive: googleClientID
        case .oneDrive: oneDriveClientID
        case .imgur: imgurClientID
        default: ""
        }
    }
}
