import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CloudUpload

/// Records requests and answers from a script of canned JSON responses.
final class MockTransport: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    var responses: [(Int, Any)]
    let lock = NSLock()
    init(_ responses: [(Int, Any)]) { self.responses = responses }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (code, body) = lock.withLock { () -> (Int, Any) in
            requests.append(request)
            return responses.isEmpty ? (200, [String: Any]()) : responses.removeFirst()
        }
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        return (data, HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!)
    }
}

func tempFile(_ name: String, _ contents: String = "data") throws -> UploadFile {
    let url = FileManager.default.temporaryDirectory.appending(path: "stash-test-\(UUID().uuidString)-\(name)")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return UploadFile(url: url, name: name)
}

@Test func s3UploadSignsAndLinks() async throws {
    var c = S3Configuration()
    c.bucket = "b"; c.accessKeyID = "AK"; c.presign = false
    let mock = MockTransport([(200, [String: Any]())])
    let record = try await S3Uploader(config: c, secret: "s", transport: mock).upload(try tempFile("x.zip"), options: UploadOptions())
    #expect(mock.requests.first?.httpMethod == "PUT")
    #expect(mock.requests.first?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("AWS4-HMAC-SHA256") == true)
    #expect(record.link.absoluteString.hasPrefix("https://b.s3.amazonaws.com/Stash/"))
    if case .s3(let keys) = record.deletion { #expect(keys.first?.hasSuffix("/x.zip") == true) } else { Issue.record("wrong deletion") }
}

@Test func s3ErrorsSurface() async throws {
    var c = S3Configuration()
    c.bucket = "b"; c.accessKeyID = "AK"
    let mock = MockTransport([(403, ["error": "SignatureDoesNotMatch"])])
    await #expect(throws: CloudError.self) { try await S3Uploader(config: c, secret: "s", transport: mock).upload(try tempFile("x"), options: UploadOptions()) }
}

@Test func imgurAlbumForSeveralImages() async throws {
    let mock = MockTransport([
        (200, ["data": ["deletehash": "h1", "link": "https://i.imgur.com/1.png"]]),
        (200, ["data": ["deletehash": "h2", "link": "https://i.imgur.com/2.png"]]),
        (200, ["data": ["id": "AB", "deletehash": "albumhash"]]),
    ])
    let record = try await ImgurUploader(clientID: "cid", transport: mock).upload([try tempFile("1.png"), try tempFile("2.png")], options: UploadOptions())
    #expect(record.link.absoluteString == "https://imgur.com/a/AB")
    #expect(mock.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Client-ID cid" })
    #expect(record.deletion == .imgur(deleteHash: "albumhash", album: true))
}

@Test func dropboxPasswordAndExpiry() async throws {
    let mock = MockTransport([(200, ["path_display": "/Folder/a.txt"]), (200, ["url": "https://www.dropbox.com/s/x"])])
    let expires = Date(timeIntervalSince1970: 1_900_000_000)
    let record = try await DropboxUploader(accessToken: "T", transport: mock)
        .upload([try tempFile("a.txt")], options: UploadOptions(destinationFolder: "Folder", password: "pw", expiresAt: expires))
    let arg = mock.requests[0].value(forHTTPHeaderField: "Dropbox-API-Arg") ?? ""
    #expect(arg.contains("\"\\/Folder\\/a.txt\"") || arg.contains("\"/Folder/a.txt\""))
    let body = try JSONSerialization.jsonObject(with: mock.requests[1].httpBody!) as! [String: Any]
    let settings = body["settings"] as! [String: Any]
    #expect(settings["requested_visibility"] as? String == "password" && settings["link_password"] as? String == "pw")
    #expect(settings["expires"] as? String == "2030-03-17T17:46:40Z")
    #expect(record.link.absoluteString == "https://www.dropbox.com/s/x" && record.deletion == .dropbox(path: "/Folder/a.txt"))
}

@Test func googleDriveInvitesByEmail() async throws {
    let mock = MockTransport([(200, ["id": "root"]), (200, ["id": "folder"]), (200, ["id": "file1"]), (200, [:] as [String: Any]),
                              (200, ["webViewLink": "https://drive.google.com/file/d/file1"])])
    let record = try await GoogleDriveUploader(accessToken: "T", transport: mock)
        .upload([try tempFile("a.pdf")], options: UploadOptions(inviteEmails: ["maya@example.com"], inviteMessage: "Hi Maya"))
    let permission = mock.requests[3]
    #expect(permission.url?.absoluteString.contains("files/file1/permissions?sendNotificationEmail=true&emailMessage=Hi%20Maya") == true)
    let body = try JSONSerialization.jsonObject(with: permission.httpBody!) as! [String: Any]
    #expect(body["emailAddress"] as? String == "maya@example.com" && body["type"] as? String == "user")
    #expect(record.deletion == .googleDrive(fileID: "file1"))
}

@Test func oneDriveAnonymousLinkForFolder() async throws {
    let mock = MockTransport([(200, ["id": "i1", "parentReference": ["id": "p"]]), (200, ["id": "i2", "parentReference": ["id": "p"]]),
                              (200, ["link": ["webUrl": "https://1drv.ms/f/x"]])])
    let record = try await OneDriveUploader(accessToken: "T", transport: mock)
        .upload([try tempFile("a.txt"), try tempFile("b.txt")], options: UploadOptions(destinationFolder: "My Stuff"))
    #expect(mock.requests[0].url?.absoluteString == "https://graph.microsoft.com/v1.0/me/drive/special/approot:/My%20Stuff/a.txt:/content")
    #expect(mock.requests[2].url?.absoluteString == "https://graph.microsoft.com/v1.0/me/drive/items/p/createLink")
    #expect(record.link.absoluteString == "https://1drv.ms/f/x" && record.deletion == .oneDrive(itemID: "p"))
}

@Test func pkceAndAuthorizeURL() {
    // RFC 7636 appendix B example.
    let pkce = PKCE(verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", state: "st")
    #expect(pkce.challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    let url = pkce.authorizationURL(for: .googleDrive, clientID: "cid", redirectURI: "http://127.0.0.1:5000/callback").absoluteString
    #expect(url.contains("code_challenge_method=S256") && url.contains("access_type=offline") && url.contains("drive.file"))
    #expect(OAuthClient.code(fromCallbackPath: "/callback?code=abc&state=st", expectedState: "st") == "abc")
    #expect(OAuthClient.code(fromCallbackPath: "/callback?code=abc&state=evil", expectedState: "st") == nil)
}

@Test func tokenExchangeAndRefresh() async throws {
    let mock = MockTransport([(200, ["access_token": "A", "refresh_token": "R", "expires_in": 3600]), (200, ["access_token": "B", "expires_in": 60])])
    let pkce = PKCE()
    let tokens = try await OAuthClient.exchange(code: "c", pkce: pkce, provider: .dropbox, clientID: "id", redirectURI: "http://127.0.0.1/callback", transport: mock)
    #expect(tokens.accessToken == "A" && tokens.refreshToken == "R")
    #expect(String(decoding: mock.requests[0].httpBody!, as: UTF8.self).contains("code_verifier=\(pkce.verifier)"))
    let refreshed = try await OAuthClient.refresh(tokens, provider: .dropbox, clientID: "id", transport: mock)
    #expect(refreshed.accessToken == "B" && refreshed.refreshToken == "R")
}

@Test func historyFilterAndExpiry() {
    var h = UploadHistory()
    h.add(UploadRecord(provider: .s3, title: "Renders", link: URL(string: "https://x/1")!, expiresAt: Date(timeIntervalSince1970: 0), deletion: .s3(keys: [])))
    h.add(UploadRecord(provider: .imgur, title: "Cat", link: URL(string: "https://i/2")!, deletion: .imgur(deleteHash: "h", album: false)))
    #expect(h.filtered("rend").count == 1)
    h.removeExpired()
    #expect(h.records.map(\.title) == ["Cat"])
}
