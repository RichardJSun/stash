import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Bring-your-own cloud services (I2–I7). Stash runs no service of its own.
public enum CloudProvider: String, Codable, CaseIterable, Sendable {
    case s3, iCloud, dropbox, googleDrive, oneDrive, imgur

    public var title: String {
        switch self {
        case .s3: "S3 / S3-Compatible"
        case .iCloud: "iCloud Drive"
        case .dropbox: "Dropbox"
        case .googleDrive: "Google Drive"
        case .oneDrive: "Microsoft OneDrive"
        case .imgur: "Imgur"
        }
    }

    /// Several files become one ZIP before uploading (Dropover: S3, iCloud).
    public var zipsMultipleFiles: Bool { self == .s3 || self == .iCloud }
}

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    public init() {}
    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudError.badResponse(0, "") }
        return (data, http)
    }
}

public enum CloudError: LocalizedError, Equatable {
    case notConfigured(String)
    case badResponse(Int, String)
    case missingField(String)
    case tooLarge(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let what): "\(what) isn't set up. Open Settings → Cloud Sharing."
        case .badResponse(let code, let body): "The service answered \(code)\(body.isEmpty ? "" : ": \(body.prefix(160))")"
        case .missingField(let f): "Unexpected response (missing \(f))"
        case .tooLarge(let what): what
        }
    }
}

/// Options gathered in the shelf before an upload (I3–I6).
public struct UploadOptions: Sendable, Equatable {
    public var title: String?
    public var destinationFolder: String?
    public var password: String?
    public var expiresAt: Date?
    public var inviteEmails: [String] = []
    public var inviteMessage: String?
    public init(title: String? = nil, destinationFolder: String? = nil, password: String? = nil, expiresAt: Date? = nil,
                inviteEmails: [String] = [], inviteMessage: String? = nil) {
        self.title = title
        self.destinationFolder = destinationFolder
        self.password = password
        self.expiresAt = expiresAt
        self.inviteEmails = inviteEmails
        self.inviteMessage = inviteMessage
    }

    /// "Uploaded on Nov 27, 2026 at 17.12" (folder names cannot contain ":" on some services).
    public static func defaultFolderName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d, yyyy 'at' HH.mm.ss"
        return "Uploaded on \(f.string(from: date))"
    }
}

/// A file to upload (already zipped if needed).
public struct UploadFile: Sendable, Equatable {
    public var url: URL
    public var name: String
    public var contentType: String
    public init(url: URL, name: String? = nil, contentType: String = "application/octet-stream") {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.contentType = contentType
    }
}

/// One entry in Recent Uploads (I9), with what's needed to delete it later.
public struct UploadRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Deletion: Codable, Equatable, Sendable {
        case s3(keys: [String])
        case imgur(deleteHash: String, album: Bool)
        case dropbox(path: String)
        case googleDrive(fileID: String)
        case oneDrive(itemID: String)
        case iCloud(path: String)
    }

    public var id = UUID()
    public var provider: CloudProvider
    public var title: String
    public var link: URL
    public var date: Date
    public var expiresAt: Date?
    public var deletion: Deletion

    public init(provider: CloudProvider, title: String, link: URL, date: Date = Date(), expiresAt: Date? = nil, deletion: Deletion) {
        self.provider = provider
        self.title = title
        self.link = link
        self.date = date
        self.expiresAt = expiresAt
        self.deletion = deletion
    }

    public func isExpired(now: Date = Date()) -> Bool { expiresAt.map { $0 < now } ?? false }
}

public struct UploadHistory: Codable, Equatable, Sendable {
    public private(set) var records: [UploadRecord] = []
    public init() {}
    public mutating func add(_ record: UploadRecord) { records.insert(record, at: 0) }
    public mutating func remove(_ id: UUID) { records.removeAll { $0.id == id } }
    public mutating func removeExpired(now: Date = Date()) { records.removeAll { $0.isExpired(now: now) } }
    public func filtered(_ query: String) -> [UploadRecord] {
        guard !query.isEmpty else { return records }
        return records.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.link.absoluteString.localizedCaseInsensitiveContains(query) }
    }
}

// MARK: - Helpers

func json(_ object: Any) -> Data { (try? JSONSerialization.data(withJSONObject: object)) ?? Data() }

func check(_ result: (Data, HTTPURLResponse)) throws -> [String: Any] {
    let (data, response) = result
    guard (200..<300).contains(response.statusCode) else {
        throw CloudError.badResponse(response.statusCode, String(decoding: data, as: UTF8.self))
    }
    if data.isEmpty { return [:] }
    return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

func iso8601(_ date: Date) -> String {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    return f.string(from: date)
}

func multipart(boundary: String, parts: [(headers: [String: String], body: Data)]) -> Data {
    var data = Data()
    for part in parts {
        data.append(Data("--\(boundary)\r\n".utf8))
        for (k, v) in part.headers { data.append(Data("\(k): \(v)\r\n".utf8)) }
        data.append(Data("\r\n".utf8))
        data.append(part.body)
        data.append(Data("\r\n".utf8))
    }
    data.append(Data("--\(boundary)--\r\n".utf8))
    return data
}

// MARK: - S3 (I6)

public struct S3Uploader: Sendable {
    public var config: S3Configuration
    public var secret: String
    public var transport: HTTPTransport
    public init(config: S3Configuration, secret: String, transport: HTTPTransport = URLSessionTransport()) {
        self.config = config
        self.secret = secret
        self.transport = transport
    }

    public func upload(_ file: UploadFile, options: UploadOptions, date: Date = Date()) async throws -> UploadRecord {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.url.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size <= 4_000_000_000 else { throw CloudError.tooLarge("S3 uploads are limited to 4 GB per file") }
        let body = try Data(contentsOf: file.url, options: .mappedIfSafe)
        let key = config.objectKey(for: file.name, date: date)
        let signer = config.signer(secret: secret)
        guard let request = config.putRequest(key: key, body: body, contentType: file.contentType, signer: signer, date: date) else {
            throw CloudError.notConfigured("S3")
        }
        _ = try check(await transport.send(request))
        guard let link = config.shareURL(key: key, signer: signer, date: date) else { throw CloudError.notConfigured("S3") }
        let expires = config.presign && config.customDomain.isEmpty ? date.addingTimeInterval(TimeInterval(config.presignExpirySeconds)) : nil
        return UploadRecord(provider: .s3, title: options.title ?? file.name, link: link, date: date, expiresAt: expires, deletion: .s3(keys: [key]))
    }

    public func delete(keys: [String]) async throws {
        for key in keys {
            guard let request = config.deleteRequest(key: key, signer: config.signer(secret: secret)) else { continue }
            _ = try check(await transport.send(request))
        }
    }

    /// "Test Credentials": upload a small file and delete it again.
    public func testCredentials() async throws {
        let key = config.objectKey(for: "stash-credentials-test.txt")
        let signer = config.signer(secret: secret)
        guard let put = config.putRequest(key: key, body: Data("Stash".utf8), contentType: "text/plain", signer: signer) else {
            throw CloudError.notConfigured("S3")
        }
        _ = try check(await transport.send(put))
        try await delete(keys: [key])
    }
}

// MARK: - Imgur (I7): anonymous uploads with the user's own Client ID

public struct ImgurUploader: Sendable {
    public var clientID: String
    public var transport: HTTPTransport
    public init(clientID: String, transport: HTTPTransport = URLSessionTransport()) {
        self.clientID = clientID
        self.transport = transport
    }

    public func upload(_ files: [UploadFile], options: UploadOptions) async throws -> UploadRecord {
        guard !clientID.isEmpty else { throw CloudError.notConfigured("Imgur") }
        var hashes: [String] = [], links: [String] = []
        for file in files {
            let boundary = "stash-\(UUID().uuidString)"
            var request = URLRequest(url: URL(string: "https://api.imgur.com/3/image")!)
            request.httpMethod = "POST"
            request.setValue("Client-ID \(clientID)", forHTTPHeaderField: "Authorization")
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = multipart(boundary: boundary, parts: [
                (["Content-Disposition": "form-data; name=\"image\"; filename=\"\(file.name)\"", "Content-Type": file.contentType],
                 try Data(contentsOf: file.url)),
            ])
            let data = try check(await transport.send(request))["data"] as? [String: Any]
            guard let hash = data?["deletehash"] as? String, let link = data?["link"] as? String else { throw CloudError.missingField("link") }
            hashes.append(hash)
            links.append(link)
        }
        if files.count == 1, let link = URL(string: links[0]) {
            return UploadRecord(provider: .imgur, title: options.title ?? files[0].name, link: link, deletion: .imgur(deleteHash: hashes[0], album: false))
        }
        // Several images: an album page shows them all.
        var request = URLRequest(url: URL(string: "https://api.imgur.com/3/album")!)
        request.httpMethod = "POST"
        request.setValue("Client-ID \(clientID)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json(["deletehashes": hashes, "title": options.title ?? "\(files.count) images"])
        let data = try check(await transport.send(request))["data"] as? [String: Any]
        guard let id = data?["id"] as? String, let hash = data?["deletehash"] as? String,
              let link = URL(string: "https://imgur.com/a/\(id)") else { throw CloudError.missingField("album id") }
        return UploadRecord(provider: .imgur, title: options.title ?? "\(files.count) images", link: link, deletion: .imgur(deleteHash: hash, album: true))
    }

    public func delete(hash: String, album: Bool) async throws {
        var request = URLRequest(url: URL(string: "https://api.imgur.com/3/\(album ? "album" : "image")/\(hash)")!)
        request.httpMethod = "DELETE"
        request.setValue("Client-ID \(clientID)", forHTTPHeaderField: "Authorization")
        _ = try check(await transport.send(request))
    }
}

// MARK: - Dropbox (I3): app-folder access

public struct DropboxUploader: Sendable {
    public var accessToken: String
    public var transport: HTTPTransport
    public init(accessToken: String, transport: HTTPTransport = URLSessionTransport()) {
        self.accessToken = accessToken
        self.transport = transport
    }

    func rpc(_ endpoint: String, _ body: [String: Any]) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/2/\(endpoint)")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json(body)
        return try check(await transport.send(request))
    }

    public func upload(_ files: [UploadFile], options: UploadOptions, date: Date = Date()) async throws -> UploadRecord {
        let folder = "/" + (options.destinationFolder ?? UploadOptions.defaultFolderName(date: date)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var lastPath = folder
        for file in files {
            var request = URLRequest(url: URL(string: "https://content.dropboxapi.com/2/files/upload")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            let arg = String(decoding: json(["path": "\(folder)/\(file.name)", "mode": "add", "autorename": true]), as: UTF8.self)
            // Dropbox-API-Arg must be ASCII: escape non-ASCII characters.
            request.setValue(arg.unicodeScalars.map { $0.isASCII ? String($0) : String(format: "\\u%04x", $0.value) }.joined(),
                             forHTTPHeaderField: "Dropbox-API-Arg")
            request.httpBody = try Data(contentsOf: file.url, options: .mappedIfSafe)
            let response = try check(await transport.send(request))
            lastPath = response["path_display"] as? String ?? "\(folder)/\(file.name)"
        }
        let shared = files.count == 1 ? lastPath : folder
        var settings: [String: Any] = ["requested_visibility": "public"]
        if let password = options.password, !password.isEmpty { settings["requested_visibility"] = "password"; settings["link_password"] = password }
        if let expires = options.expiresAt { settings["expires"] = iso8601(expires) }
        let link = try await rpc("sharing/create_shared_link_with_settings", ["path": shared, "settings": settings])
        guard let url = (link["url"] as? String).flatMap(URL.init(string:)) else { throw CloudError.missingField("url") }
        return UploadRecord(provider: .dropbox, title: options.title ?? (files.count == 1 ? files[0].name : "\(files.count) files"),
                            link: url, date: date, expiresAt: options.expiresAt, deletion: .dropbox(path: shared))
    }

    public func delete(path: String) async throws {
        _ = try await rpc("files/delete_v2", ["path": path])
    }
}

// MARK: - Google Drive (I4): drive.file scope (only files Stash created)

public struct GoogleDriveUploader: Sendable {
    public var accessToken: String
    public var transport: HTTPTransport
    public init(accessToken: String, transport: HTTPTransport = URLSessionTransport()) {
        self.accessToken = accessToken
        self.transport = transport
    }

    func request(_ method: String, _ url: String, body: Data? = nil, contentType: String = "application/json") -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method
        r.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if body != nil { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        r.httpBody = body
        return r
    }

    func createFolder(_ name: String, parent: String?) async throws -> String {
        var meta: [String: Any] = ["name": name, "mimeType": "application/vnd.google-apps.folder"]
        if let parent { meta["parents"] = [parent] }
        let r = try check(await transport.send(request("POST", "https://www.googleapis.com/drive/v3/files", body: json(meta))))
        guard let id = r["id"] as? String else { throw CloudError.missingField("id") }
        return id
    }

    public func upload(_ files: [UploadFile], options: UploadOptions, date: Date = Date()) async throws -> UploadRecord {
        let root = try await createFolder("Stash Uploads", parent: nil)
        let folder = try await createFolder(options.destinationFolder ?? UploadOptions.defaultFolderName(date: date), parent: root)
        var lastFile = folder
        for file in files {
            let boundary = "stash-\(UUID().uuidString)"
            let body = multipart(boundary: boundary, parts: [
                (["Content-Type": "application/json; charset=UTF-8"], json(["name": file.name, "parents": [folder]])),
                (["Content-Type": file.contentType], try Data(contentsOf: file.url, options: .mappedIfSafe)),
            ])
            let r = try check(await transport.send(request("POST", "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart",
                                                          body: body, contentType: "multipart/related; boundary=\(boundary)")))
            lastFile = r["id"] as? String ?? folder
        }
        let target = files.count == 1 ? lastFile : folder
        if options.inviteEmails.isEmpty {
            _ = try check(await transport.send(request("POST", "https://www.googleapis.com/drive/v3/files/\(target)/permissions",
                                                      body: json(["role": "reader", "type": "anyone"]))))
        } else {
            let message = (options.inviteMessage ?? "").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            for email in options.inviteEmails {
                var perm: [String: Any] = ["role": "reader", "type": "user", "emailAddress": email]
                if let expires = options.expiresAt { perm["expirationTime"] = iso8601(expires) }
                _ = try check(await transport.send(request(
                    "POST", "https://www.googleapis.com/drive/v3/files/\(target)/permissions?sendNotificationEmail=true&emailMessage=\(message)",
                    body: json(perm))))
            }
        }
        let info = try check(await transport.send(request("GET", "https://www.googleapis.com/drive/v3/files/\(target)?fields=webViewLink")))
        guard let link = (info["webViewLink"] as? String).flatMap(URL.init(string:)) else { throw CloudError.missingField("webViewLink") }
        return UploadRecord(provider: .googleDrive, title: options.title ?? (files.count == 1 ? files[0].name : "\(files.count) files"),
                            link: link, date: date, expiresAt: options.expiresAt, deletion: .googleDrive(fileID: target))
    }

    public func delete(fileID: String) async throws {
        _ = try check(await transport.send(request("DELETE", "https://www.googleapis.com/drive/v3/files/\(fileID)")))
    }
}

// MARK: - OneDrive (I5): Apps/Stash folder

public struct OneDriveUploader: Sendable {
    public var accessToken: String
    public var transport: HTTPTransport
    static let simpleLimit: Int64 = 4_000_000
    public init(accessToken: String, transport: HTTPTransport = URLSessionTransport()) {
        self.accessToken = accessToken
        self.transport = transport
    }

    func request(_ method: String, _ url: String, body: Data? = nil, contentType: String = "application/json") -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = method
        r.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if body != nil { r.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        r.httpBody = body
        return r
    }

    static func path(_ s: String) -> String { SigV4.encode(s, keepSlash: true) }

    public func upload(_ files: [UploadFile], options: UploadOptions, date: Date = Date()) async throws -> UploadRecord {
        let folder = options.destinationFolder ?? UploadOptions.defaultFolderName(date: date)
        let base = "https://graph.microsoft.com/v1.0/me/drive/special/approot:/\(Self.path(folder))"
        var lastItem = "", parent = ""
        for file in files {
            let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
            let item: [String: Any]
            if Int64(data.count) <= Self.simpleLimit {
                item = try check(await transport.send(request("PUT", "\(base)/\(Self.path(file.name)):/content", body: data, contentType: file.contentType)))
            } else {
                let session = try check(await transport.send(request("POST", "\(base)/\(Self.path(file.name)):/createUploadSession",
                                                                    body: json(["item": ["@microsoft.graph.conflictBehavior": "rename"]]))))
                guard let uploadURL = session["uploadUrl"] as? String else { throw CloudError.missingField("uploadUrl") }
                var offset = 0, last: [String: Any] = [:]
                let chunk = 10 * 327_680  // multiple of 320 KiB
                while offset < data.count {
                    let end = min(offset + chunk, data.count)
                    var r = URLRequest(url: URL(string: uploadURL)!)
                    r.httpMethod = "PUT"
                    r.setValue("bytes \(offset)-\(end - 1)/\(data.count)", forHTTPHeaderField: "Content-Range")
                    r.httpBody = data.subdata(in: offset..<end)
                    last = try check(await transport.send(r))
                    offset = end
                }
                item = last
            }
            lastItem = item["id"] as? String ?? lastItem
            parent = (item["parentReference"] as? [String: Any])?["id"] as? String ?? parent
        }
        let target = files.count == 1 ? lastItem : parent
        guard !target.isEmpty else { throw CloudError.missingField("id") }
        let link: URL
        if options.inviteEmails.isEmpty {
            let r = try check(await transport.send(request("POST", "https://graph.microsoft.com/v1.0/me/drive/items/\(target)/createLink",
                                                          body: json(["type": "view", "scope": "anonymous"]))))
            guard let url = ((r["link"] as? [String: Any])?["webUrl"] as? String).flatMap(URL.init(string:)) else { throw CloudError.missingField("webUrl") }
            link = url
        } else {
            let body: [String: Any] = ["recipients": options.inviteEmails.map { ["email": $0] }, "message": options.inviteMessage ?? "",
                                       "requireSignIn": true, "sendInvitation": true, "roles": ["read"]]
            _ = try check(await transport.send(request("POST", "https://graph.microsoft.com/v1.0/me/drive/items/\(target)/invite", body: json(body))))
            let r = try check(await transport.send(request("GET", "https://graph.microsoft.com/v1.0/me/drive/items/\(target)?select=webUrl")))
            guard let url = (r["webUrl"] as? String).flatMap(URL.init(string:)) else { throw CloudError.missingField("webUrl") }
            link = url
        }
        return UploadRecord(provider: .oneDrive, title: options.title ?? (files.count == 1 ? files[0].name : "\(files.count) files"),
                            link: link, date: date, deletion: .oneDrive(itemID: target))
    }

    public func delete(itemID: String) async throws {
        _ = try check(await transport.send(request("DELETE", "https://graph.microsoft.com/v1.0/me/drive/items/\(itemID)")))
    }
}
