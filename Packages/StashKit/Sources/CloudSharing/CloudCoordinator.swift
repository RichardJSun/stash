#if canImport(AppKit)
import Actions
import ActionsCore
import AppKit
import CloudUpload
import Preferences
import ShelfUI
import ShelfWindowing
import StashCore

/// Runs uploads from shelves (I1–I10, bring-your-own storage): asks for options in the shelf, zips
/// when needed, shows progress with Cancel, copies the link, records it in Recent Uploads.
@MainActor
public final class CloudCoordinator {
    let settingsStore: SettingsStore
    /// Replaces the network for tests.
    public var transport: HTTPTransport = URLSessionTransport()

    public init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    var cloud: CloudSettings { settingsStore.settings.cloud }

    public static func provider(for action: ActionID) -> CloudProvider? {
        switch action {
        case .uploadStashS3: .s3
        case .uploadICloud: .iCloud
        case .uploadDropbox: .dropbox
        case .uploadGoogleDrive: .googleDrive
        case .uploadOneDrive: .oneDrive
        case .uploadImgur: .imgur
        default: nil
        }
    }

    public func isConfigured(_ action: ActionID) -> Bool {
        guard let provider = Self.provider(for: action), settingsStore.settings.onlineFeaturesEnabled else { return false }
        switch provider {
        case .iCloud: return cloud.enabled.contains(.iCloud) && ICloudUploader.isAvailable
        case .s3: return cloud.enabled.contains(.s3) && !cloud.s3.accessKeyID.isEmpty && Keychain.get("s3.secret") != nil
        case .imgur: return cloud.enabled.contains(.imgur) && !cloud.imgurClientID.isEmpty
        case .dropbox, .googleDrive, .oneDrive: return cloud.enabled.contains(provider) && Keychain.tokens(for: provider) != nil
        }
    }

    // MARK: Upload flow

    public func upload(_ action: ActionID, shelf: ShelfWindowController, items: [ShelfItem]) {
        guard let provider = Self.provider(for: action) else { return }
        guard settingsStore.settings.onlineFeaturesEnabled else {
            shelf.model.flash("Network features are off in Settings → General")
            return
        }
        guard isConfigured(action) else { shelf.model.flash("Set up \(provider.title) in Settings → Cloud Sharing"); return }
        if provider == .s3, cloud.s3.skipSheet {
            start(provider, shelf: shelf, items: items, options: UploadOptions(), zip: true)
            return
        }
        let subtitle = Shelf.defaultTitle(for: items)
        let expiryChoices: [(id: String, title: String)] = [("0", "Never"), ("1", "1 day"), ("3", "3 days"), ("7", "7 days"), ("30", "30 days")]
        var fields: [FormField] = [FormField("title", "Title", .text(placeholder: subtitle, secure: false), initial: .text(""))]
        switch provider {
        case .s3:
            fields += [
                FormField("acl", "Access", .choice(S3Configuration.ACL.allCases.map { ($0.rawValue, $0.title) }), initial: .choice(cloud.s3.acl.rawValue)),
                FormField("presign", "Presigned link", .toggle, initial: .bool(cloud.s3.presign)),
                FormField("expiry", "Link expires in", .choice(expiryChoices.filter { $0.id != "0" && $0.id != "30" }),
                          initial: .choice("\(max(1, cloud.s3.presignExpirySeconds / 86_400))"), visibleWhen: ("presign", .bool(true))),
            ]
        case .dropbox:
            fields += [
                FormField("folder", "Folder", .text(placeholder: UploadOptions.defaultFolderName(), secure: false), initial: .text("")),
                FormField("password", "Password", .text(placeholder: "Optional (Dropbox Plus)", secure: true), initial: .text("")),
                FormField("expiry", "Link expires", .choice(expiryChoices), initial: .choice("0")),
                FormField("zip", "Create ZIP archive", .toggle, initial: .bool(items.count > 1)),
            ]
        case .googleDrive, .oneDrive:
            fields += [
                FormField("folder", "Folder", .text(placeholder: UploadOptions.defaultFolderName(), secure: false), initial: .text("")),
                FormField("emails", "Invite by email", .text(placeholder: "Optional, comma-separated", secure: false), initial: .text("")),
                FormField("message", "Message", .text(placeholder: "Optional", secure: false), initial: .text("")),
                FormField("zip", "Create ZIP archive", .toggle, initial: .bool(false)),
            ]
            if provider == .googleDrive { fields.insert(FormField("expiry", "Invite expires", .choice(expiryChoices), initial: .choice("0")), at: 3) }
        case .iCloud, .imgur:
            start(provider, shelf: shelf, items: items, options: UploadOptions(), zip: provider.zipsMultipleFiles)
            return
        }
        let form = ActionForm(title: ActionID(rawValue: actionID(for: provider))?.title.replacingOccurrences(of: "…", with: "") ?? "Upload",
                              subtitle: subtitle, primaryTitle: "Upload", fields: fields) { [weak self, weak shelf] v in
            guard let self, let shelf else { return }
            let days = Double(v["expiry"]?.string ?? "0") ?? 0
            var options = UploadOptions()
            options.title = v["title"].flatMap { $0.string.isEmpty ? nil : $0.string }
            options.destinationFolder = v["folder"].flatMap { $0.string.isEmpty ? nil : $0.string }
            options.password = v["password"].flatMap { $0.string.isEmpty ? nil : $0.string }
            options.expiresAt = days > 0 ? Date().addingTimeInterval(days * 86_400) : nil
            options.inviteEmails = (v["emails"]?.string ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.contains("@") }
            options.inviteMessage = v["message"].flatMap { $0.string.isEmpty ? nil : $0.string }
            if provider == .s3 {
                // Remember ACL and link settings for next time (5.0.3).
                self.settingsStore.update {
                    $0.cloud.s3.acl = S3Configuration.ACL(rawValue: v["acl"]?.string ?? "") ?? .none
                    $0.cloud.s3.presign = v["presign"]?.bool ?? true
                    if days > 0 { $0.cloud.s3.presignExpirySeconds = Int(days * 86_400) }
                }
            }
            self.start(provider, shelf: shelf, items: items, options: options, zip: provider.zipsMultipleFiles || (v["zip"]?.bool ?? false))
        }
        shelf.presentForm(form)
    }

    func actionID(for provider: CloudProvider) -> String {
        switch provider {
        case .s3: ActionID.uploadStashS3.rawValue
        case .iCloud: ActionID.uploadICloud.rawValue
        case .dropbox: ActionID.uploadDropbox.rawValue
        case .googleDrive: ActionID.uploadGoogleDrive.rawValue
        case .oneDrive: ActionID.uploadOneDrive.rawValue
        case .imgur: ActionID.uploadImgur.rawValue
        }
    }

    /// Zips when the provider takes one file (or the user asked), and always zips folders.
    nonisolated static func prepare(_ items: [ShelfItem], zip: Bool, title: String?) throws -> [UploadFile] {
        let urls = items.map(\.url)
        let hasFolders = urls.contains { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        if (zip && urls.count > 1) || hasFolders {
            let name = (title?.isEmpty == false ? title! : (urls.count == 1 ? urls[0].lastPathComponent : "Archive"))
                .replacingOccurrences(of: "/", with: "-")
            return [UploadFile(url: try FileProcessing.makeZIP(urls, name: name), contentType: "application/zip")]
        }
        return urls.map { UploadFile(url: $0, contentType: Self.contentType(for: $0)) }
    }

    nonisolated static func contentType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "heic": "image/heic"
        case "webp": "image/webp"
        case "pdf": "application/pdf"
        case "zip": "application/zip"
        case "txt", "md": "text/plain; charset=utf-8"
        case "mov": "video/quicktime"
        case "mp4": "video/mp4"
        default: "application/octet-stream"
        }
    }

    func start(_ provider: CloudProvider, shelf: ShelfWindowController, items: [ShelfItem], options: UploadOptions, zip: Bool) {
        let cloud = cloud, transport = transport
        let task = Task { @MainActor [weak self] () -> UploadRecord in
            let files = try await Task.detached { try Self.prepare(items, zip: zip, title: options.title) }.value
            return try await self?.perform(provider, files: files, options: options, cloud: cloud, transport: transport)
                ?? { throw CancellationError() }()
        }
        shelf.beginProgress("Uploading…") { task.cancel() }
        Task { @MainActor [weak self, weak shelf] in
            let result = await task.result
            guard let shelf else { return }
            shelf.endProgress()
            switch result {
            case .success(let record):
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(record.link.absoluteString, forType: .string)
                self?.settingsStore.update { $0.cloud.history.add(record) }
                shelf.model.flash("Link copied to the clipboard")
                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            case .failure(let error):
                if !(error is CancellationError) { shelf.model.flash(error.localizedDescription) }
            }
        }
    }

    func perform(_ provider: CloudProvider, files: [UploadFile], options: UploadOptions, cloud: CloudSettings,
                 transport: HTTPTransport) async throws -> UploadRecord {
        switch provider {
        case .s3:
            guard let secret = Keychain.get("s3.secret") else { throw CloudError.notConfigured("S3") }
            return try await S3Uploader(config: cloud.s3, secret: secret, transport: transport).upload(files[0], options: options)
        case .iCloud:
            return try await ICloudUploader.upload(files[0], options: options)
        case .imgur:
            return try await ImgurUploader(clientID: cloud.imgurClientID, transport: transport).upload(files, options: options)
        case .dropbox:
            return try await DropboxUploader(accessToken: try await token(.dropbox, cloud: cloud, transport: transport), transport: transport)
                .upload(files, options: options)
        case .googleDrive:
            return try await GoogleDriveUploader(accessToken: try await token(.googleDrive, cloud: cloud, transport: transport), transport: transport)
                .upload(files, options: options)
        case .oneDrive:
            return try await OneDriveUploader(accessToken: try await token(.oneDrive, cloud: cloud, transport: transport), transport: transport)
                .upload(files, options: options)
        }
    }

    /// A valid access token, refreshed when it has expired.
    func token(_ provider: CloudProvider, cloud: CloudSettings, transport: HTTPTransport) async throws -> String {
        guard var tokens = Keychain.tokens(for: provider), let oauth = OAuthProvider.forProvider(provider) else {
            throw CloudError.notConfigured(provider.title)
        }
        if tokens.isExpired() {
            tokens = try await OAuthClient.refresh(tokens, provider: oauth, clientID: cloud.clientID(for: provider), transport: transport)
            Keychain.setTokens(tokens, for: provider)
        }
        return tokens.accessToken
    }

    // MARK: Accounts

    /// "Connect Dropbox / Google Drive / OneDrive" in Settings.
    public func connect(_ provider: CloudProvider) async throws {
        guard let oauth = OAuthProvider.forProvider(provider) else { return }
        let tokens = try await LoopbackOAuth.signIn(oauth, clientID: cloud.clientID(for: provider))
        Keychain.setTokens(tokens, for: provider)
        settingsStore.update { $0.cloud.enabled.insert(provider) }
    }

    /// "Disable" removes credentials from the Keychain.
    public func disconnect(_ provider: CloudProvider) {
        switch provider {
        case .s3: Keychain.delete("s3.secret")
        case .dropbox, .googleDrive, .oneDrive: Keychain.setTokens(nil, for: provider)
        default: break
        }
        settingsStore.update { $0.cloud.enabled.remove(provider) }
    }

    public func testS3Credentials() async throws {
        guard let secret = Keychain.get("s3.secret") else { throw CloudError.notConfigured("S3") }
        try await S3Uploader(config: cloud.s3, secret: secret, transport: transport).testCredentials()
    }

    // MARK: Recent Uploads (I9)

    /// Deletes the uploaded content (revoking the link) and removes the record.
    public func delete(_ record: UploadRecord) async throws {
        let cloud = cloud, transport = transport
        switch record.deletion {
        case .s3(let keys):
            if let secret = Keychain.get("s3.secret") { try await S3Uploader(config: cloud.s3, secret: secret, transport: transport).delete(keys: keys) }
        case .imgur(let hash, let album):
            try await ImgurUploader(clientID: cloud.imgurClientID, transport: transport).delete(hash: hash, album: album)
        case .dropbox(let path):
            try await DropboxUploader(accessToken: try await token(.dropbox, cloud: cloud, transport: transport), transport: transport).delete(path: path)
        case .googleDrive(let id):
            try await GoogleDriveUploader(accessToken: try await token(.googleDrive, cloud: cloud, transport: transport), transport: transport).delete(fileID: id)
        case .oneDrive(let id):
            try await OneDriveUploader(accessToken: try await token(.oneDrive, cloud: cloud, transport: transport), transport: transport).delete(itemID: id)
        case .iCloud(let path):
            try? FileManager.default.removeItem(atPath: path)
        }
        settingsStore.update { $0.cloud.history.remove(record.id) }
    }

    /// Recent Uploads submenu for the menu bar: open, copy link, and ⌥ Delete & Revoke.
    public func recentUploadsMenuItem() -> NSMenuItem? {
        let records = cloud.history.records.prefix(10)
        guard !records.isEmpty else { return nil }
        let item = NSMenuItem(title: "Recent Uploads", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for record in records {
            let entry = NSMenuItem(title: record.title, action: nil, keyEquivalent: "")
            entry.subtitle = "\(record.provider.title) · \(record.date.formatted(.relative(presentation: .named)))\(record.isExpired() ? " · expired" : "")"
            let actions = NSMenu()
            actions.addItem(ClosureMenuItem(title: "Open Link") { NSWorkspace.shared.open(record.link) })
            actions.addItem(ClosureMenuItem(title: "Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(record.link.absoluteString, forType: .string)
            })
            actions.addItem(.separator())
            actions.addItem(ClosureMenuItem(title: "Delete & Revoke") { [weak self] in
                Task { @MainActor in try? await self?.delete(record) }
            })
            actions.addItem(ClosureMenuItem(title: "Remove from History") { [weak self] in
                self?.settingsStore.update { $0.cloud.history.remove(record.id) }
            })
            entry.submenu = actions
            sub.addItem(entry)
        }
        sub.addItem(.separator())
        sub.addItem(ClosureMenuItem(title: "Remove Expired") { [weak self] in self?.settingsStore.update { $0.cloud.history.removeExpired() } })
        item.submenu = sub
        return item
    }
}
#endif
