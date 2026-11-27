#if canImport(AppKit)
import AppKit
import CloudUpload
import Network
import Security

/// Access keys and OAuth tokens live in the login Keychain (Dropover: "securely stores … in the Keychain").
public enum Keychain {
    static let service = "io.github.richardjsun.stash.cloud"

    public static func get(_ account: String) -> String? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                      kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func set(_ value: String, for account: String) -> Bool {
        delete(account)
        let attrs: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account,
                                      kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
        return SecItemAdd(attrs as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(_ account: String) {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(query as CFDictionary)
    }

    public static func tokens(for provider: CloudProvider) -> OAuthTokens? {
        get("oauth.\(provider.rawValue)").flatMap { try? JSONDecoder().decode(OAuthTokens.self, from: Data($0.utf8)) }
    }

    public static func setTokens(_ tokens: OAuthTokens?, for provider: CloudProvider) {
        guard let tokens, let data = try? JSONEncoder().encode(tokens) else { delete("oauth.\(provider.rawValue)"); return }
        set(String(decoding: data, as: UTF8.self), for: "oauth.\(provider.rawValue)")
    }
}

/// A flag that flips once, safely across queues (continuations must resume exactly once).
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func claim() -> Bool { lock.withLock { if fired { return false }; fired = true; return true } }
}

/// Receives the OAuth redirect on http://127.0.0.1:<port>/callback (RFC 8252 loopback redirect).
public final class LoopbackOAuth: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "Stash OAuth")
    public private(set) var port: UInt16 = 0

    public init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    public var redirectURI: String { "http://127.0.0.1:\(port)/callback" }

    /// Starts listening; returns once the port is known.
    public func start() async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let once = Once()
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready: if once.claim() { self?.port = self?.listener.port?.rawValue ?? 0; c.resume() }
                case .failed(let e): if once.claim() { c.resume(throwing: e) }
                default: break
                }
            }
            listener.newConnectionHandler = { _ in }
            listener.start(queue: queue)
        }
    }

    /// Waits for the browser to hit /callback and returns the request path.
    public func waitForCallback(timeout: TimeInterval = 300) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { [self] in
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                    let once = Once()
                    self.listener.newConnectionHandler = { connection in
                        connection.start(queue: self.queue)
                        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
                            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                            let path = text.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                            let page = "<html><body style='font:15px -apple-system;text-align:center;padding:60px'>"
                                + "<h2>Stash is connected</h2><p>You can close this window.</p></body></html>"
                            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
                            connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
                            if path.hasPrefix("/callback"), once.claim() { c.resume(returning: path) }
                        }
                    }
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw CloudError.notConfigured("Sign-in timed out; it")
            }
            let path = try await group.next()!
            group.cancelAll()
            return path
        }
    }

    public func stop() { listener.cancel() }

    /// Full sign-in: opens the browser and returns tokens.
    @MainActor
    public static func signIn(_ provider: OAuthProvider, clientID: String) async throws -> OAuthTokens {
        guard !clientID.isEmpty else { throw CloudError.notConfigured(provider.name) }
        let loopback = try LoopbackOAuth()
        try await loopback.start()
        defer { loopback.stop() }
        let pkce = PKCE()
        NSWorkspace.shared.open(pkce.authorizationURL(for: provider, clientID: clientID, redirectURI: loopback.redirectURI))
        let path = try await loopback.waitForCallback()
        guard let code = OAuthClient.code(fromCallbackPath: path, expectedState: pkce.state) else { throw CloudError.missingField("code") }
        return try await OAuthClient.exchange(code: code, pkce: pkce, provider: provider, clientID: clientID, redirectURI: loopback.redirectURI)
    }
}

/// iCloud Drive (I2): copies into Stash's iCloud folder and publishes a public link.
/// Needs an iCloud container entitlement, so it is only available in builds signed with a team.
public enum ICloudUploader {
    public static var isAvailable: Bool {
        FileManager.default.ubiquityIdentityToken != nil && FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil
    }

    public static func upload(_ file: UploadFile, options: UploadOptions) async throws -> UploadRecord {
        guard let container = FileManager.default.url(forUbiquityContainerIdentifier: nil) else { throw CloudError.notConfigured("iCloud Drive") }
        let folder = container.appending(path: "Documents/Stash Uploads/\(options.destinationFolder ?? UploadOptions.defaultFolderName())",
                                         directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: file.name)
        try FileManager.default.copyItem(at: file.url, to: target)
        for _ in 0..<600 {  // wait up to 5 minutes for the upload
            let values = try? target.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey])
            if values?.ubiquitousItemIsUploaded == true { break }
            try await Task.sleep(for: .milliseconds(500))
        }
        var expiration: NSDate?
        let link = try FileManager.default.url(forPublishingUbiquitousItemAt: target, expiration: &expiration)
        return UploadRecord(provider: .iCloud, title: options.title ?? file.name, link: link, expiresAt: expiration as Date?,
                            deletion: .iCloud(path: target.path))
    }
}
#endif
