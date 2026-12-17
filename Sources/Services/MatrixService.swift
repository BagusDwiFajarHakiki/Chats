import UIKit
import MatrixSDK

extension Notification.Name {
    static let matrixRoomsUpdated = Notification.Name("ChatsMatrixRoomsUpdated")
    static let matrixSessionStateChanged = Notification.Name("ChatsMatrixSessionStateChanged")
    static let matrixVerificationUpdated = Notification.Name("ChatsMatrixVerificationUpdated")
    static let matrixDidLogout = Notification.Name("ChatsMatrixDidLogout")
}

/// Mengelola sesi Matrix, sinkronisasi ringan, penyimpanan lokal, media, dan E2EE.
final class MatrixService {

    static let shared = MatrixService()

    private(set) var restClient: MXRestClient?
    private(set) var session: MXSession?
    private var fileStore: MXFileStore?
    private var pendingLoginClient: MXRestClient?

    private var observers: [NSObjectProtocol] = []
    private let imageCache = NSCache<NSString, UIImage>()
    private let mediaURLCache = NSCache<NSString, NSURL>()
    private let openedViewOnceKey = "chats.openedViewOnceEventIds"

    private(set) var isSyncingInitialData = false
    private(set) var lastSyncErrorMessage: String?

    /// Transaksi verifikasi SAS (emoji) yang sedang aktif, bila ada.
    var activeSASTransaction: MXSASTransaction? {
        didSet {
            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
        }
    }

    var isLoggedIn: Bool {
        return CredentialStore.load() != nil
    }

    var isCurrentDeviceVerified: Bool {
        guard let session = session,
              let crypto = session.crypto,
              let userId = session.myUserId,
              let deviceId = session.myDeviceId else {
            return false
        }
        if let info = crypto.device(withDeviceId: deviceId, ofUser: userId) {
            return info.trustLevel.isVerified
        }
        return false
    }

    private init() {
        imageCache.countLimit = 80
        mediaURLCache.countLimit = 120
    }

    // MARK: - Login & Session Lifecycle

    func login(homeServerString: String, username: String, password: String, completion: @escaping (Result<Void, Error>) -> Void) {
        let normalizedURL = normalizeHomeServerURL(homeServerString)
        guard let url = URL(string: normalizedURL) else {
            let err = NSError(domain: "Chats", code: -1, userInfo: [NSLocalizedDescriptionKey: "URL homeserver tidak valid."])
            completion(.failure(err))
            return
        }

        let trimmedInput = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = MXRestClient(homeServer: url, unrecognizedCertificateHandler: nil)
        // Simpan referensi kuat selama login berlangsung agar tidak terdealokasi oleh ARC
        self.pendingLoginClient = client

        let isEmailLogin = trimmedInput.contains("@") && !trimmedInput.hasPrefix("@")
        if isEmailLogin {
            let parameters: [String: Any] = [
                "type": "m.login.password",
                "identifier": [
                    "type": "m.id.thirdparty",
                    "medium": "email",
                    "address": trimmedInput
                ],
                "password": password,
                "initial_device_display_name": "Chats iOS"
            ]
            client.login(parameters: parameters) { [weak self] (response: MXResponse<[String: Any]>) in
                DispatchQueue.main.async {
                    self?.pendingLoginClient = nil
                    switch response {
                    case .success(let json):
                        guard let accessToken = json["access_token"] as? String,
                              let userId = json["user_id"] as? String else {
                            let err = NSError(domain: "Chats", code: -7, userInfo: [NSLocalizedDescriptionKey: "Respon login email tidak lengkap dari server."])
                            completion(.failure(err))
                            return
                        }
                        let creds = MXCredentials(homeServer: normalizedURL, userId: userId, accessToken: accessToken)
                        creds.deviceId = json["device_id"] as? String
                        CredentialStore.save(credentials: creds)
                        self?.startSession(with: creds)
                        completion(.success(()))
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            }
            return
        }

        client.login(type: .password, username: trimmedInput, password: password) { [weak self] (response: MXResponse<MXCredentials>) in
            DispatchQueue.main.async {
                self?.pendingLoginClient = nil
                switch response {
                case .success(let credentials):
                    CredentialStore.save(credentials: credentials)
                    // Mulai sinkronisasi di latar belakang dan langsung masuk ke daftar chat
                    self?.startSession(with: credentials)
                    completion(.success(()))
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
    }

    func restoreSavedSession(completion: ((Result<Void, Error>) -> Void)? = nil) {
        guard let credentials = CredentialStore.load() else {
            let err = NSError(domain: "Chats", code: -2, userInfo: [NSLocalizedDescriptionKey: "Belum ada sesi tersimpan."])
            completion?(.failure(err))
            return
        }
        startSession(with: credentials, completion: completion)
    }

    private func startSession(with credentials: MXCredentials, completion: ((Result<Void, Error>) -> Void)? = nil) {
        teardownSessionOnly()

        let client = MXRestClient(
            credentials: credentials,
            unrecognizedCertificateHandler: nil,
            persistentTokenDataHandler: nil,
            unauthenticatedHandler: { [weak self] _, isSoftLogout, _, completion in
                DispatchQueue.main.async {
                    if !isSoftLogout {
                        self?.forceLocalLogout()
                    }
                    completion?()
                }
            }
        )

        let mxSession = MXSession(matrixRestClient: client)
        let store = MXFileStore()

        self.restClient = client
        self.session = mxSession
        self.fileStore = store
        self.isSyncingInitialData = true
        self.lastSyncErrorMessage = nil

        registerSDKObservers()

        guard let mxSession = mxSession else { return }

        mxSession.setStore(store) { [weak self] (storeResponse: MXResponse<Void>) in
            switch storeResponse {
            case .success:
                let filter = MXFilterJSONModel.syncFilterForLazyLoading(withMessageLimit: 15)
                if let filter = filter {
                    mxSession.start(withSyncFilter: filter) { (syncResponse: MXResponse<Void>) in
                        DispatchQueue.main.async {
                            self?.handleSessionStartResult(syncResponse, completion: completion)
                        }
                    }
                } else {
                    mxSession.start { (syncResponse: MXResponse<Void>) in
                        DispatchQueue.main.async {
                            self?.handleSessionStartResult(syncResponse, completion: completion)
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    self?.isSyncingInitialData = false
                    self?.lastSyncErrorMessage = error.localizedDescription
                    completion?(.failure(error))
                }
            }
        }
    }

    private func handleSessionStartResult(_ response: MXResponse<Void>, completion: ((Result<Void, Error>) -> Void)?) {
        isSyncingInitialData = false
        switch response {
        case .success:
            lastSyncErrorMessage = nil
            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
            NotificationCenter.default.post(name: .matrixSessionStateChanged, object: nil)
            completion?(.success(()))
        case .failure(let error):
            lastSyncErrorMessage = error.localizedDescription
            NotificationCenter.default.post(name: .matrixSessionStateChanged, object: nil)
            completion?(.failure(error))
        }
    }

    func logout(completion: (() -> Void)? = nil) {
        if let session = session {
            session.logout { [weak self] _ in
                DispatchQueue.main.async {
                    self?.forceLocalLogout()
                    completion?()
                }
            }
        } else {
            forceLocalLogout()
            completion?()
        }
    }

    func clearLocalCacheAndResync(completion: ((Result<Void, Error>) -> Void)? = nil) {
        let saved = CredentialStore.load()
        teardownSessionOnly()
        fileStore?.deleteAllData()
        fileStore = nil
        imageCache.removeAllObjects()
        mediaURLCache.removeAllObjects()
        if let creds = saved {
            startSession(with: creds, completion: completion)
        }
    }

    private func forceLocalLogout() {
        teardownSessionOnly()
        fileStore?.deleteAllData()
        fileStore = nil
        CredentialStore.delete()
        imageCache.removeAllObjects()
        mediaURLCache.removeAllObjects()
        NotificationCenter.default.post(name: .matrixDidLogout, object: nil)
    }

    private func teardownSessionOnly() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        activeSASTransaction = nil
        session?.close()
        session = nil
        restClient = nil
    }

    // MARK: - Observers & Verification

    private func registerSDKObservers() {
        let nc = NotificationCenter.default

        let syncObs = nc.addObserver(forName: NSNotification.Name.mxSessionDidSync, object: nil, queue: .main) { _ in
            nc.post(name: .matrixRoomsUpdated, object: nil)
        }

        let summaryObs = nc.addObserver(forName: NSNotification.Name.mxRoomSummaryDidChange, object: nil, queue: .main) { _ in
            nc.post(name: .matrixRoomsUpdated, object: nil)
        }

        let stateObs = nc.addObserver(forName: NSNotification.Name.mxSessionStateDidChange, object: nil, queue: .main) { _ in
            nc.post(name: .matrixSessionStateChanged, object: nil)
        }

        let newReqObs = nc.addObserver(forName: NSNotification.Name.MXKeyVerificationManagerNewRequest, object: nil, queue: .main) { [weak self] note in
            guard let req = note.userInfo?[MXKeyVerificationManagerNotificationRequestKey] as? MXKeyVerificationRequest else {
                return
            }
            self?.handleIncomingVerificationRequest(req)
        }

        let newTxObs = nc.addObserver(forName: NSNotification.Name.MXKeyVerificationManagerNewTransaction, object: nil, queue: .main) { [weak self] note in
            guard let tx = note.userInfo?[MXKeyVerificationManagerNotificationTransactionKey] as? MXSASTransaction else {
                return
            }
            self?.handleSASTransaction(tx)
        }

        let txChangedObs = nc.addObserver(forName: NSNotification.Name.MXKeyVerificationTransactionDidChange, object: nil, queue: .main) { [weak self] note in
            guard let tx = note.object as? MXSASTransaction else { return }
            self?.handleSASTransaction(tx)
        }

        observers = [syncObs, summaryObs, stateObs, newReqObs, newTxObs, txChangedObs]
    }

    private func handleIncomingVerificationRequest(_ request: MXKeyVerificationRequest) {
        guard request.state == MXKeyVerificationRequestStatePending else { return }
        request.accept(withMethods: [MXKeyVerificationMethodSAS], success: { [weak self] in
            self?.session?.crypto?.keyVerificationManager.beginKeyVerification(
                from: request,
                method: MXKeyVerificationMethodSAS,
                success: { tx in
                    if let sas = tx as? MXSASTransaction {
                        DispatchQueue.main.async {
                            self?.activeSASTransaction = sas
                        }
                    }
                },
                failure: { _ in }
            )
        }, failure: { _ in })
    }

    private func handleSASTransaction(_ tx: MXSASTransaction) {
        if let incoming = tx as? MXIncomingSASTransaction,
           incoming.state == MXSASTransactionStateIncomingShowAccept {
            incoming.accept()
        }
        activeSASTransaction = tx
    }

    func requestSelfVerification(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let session = session,
              let crypto = session.crypto,
              let userId = session.myUserId else {
            let err = NSError(domain: "Chats", code: -3, userInfo: [NSLocalizedDescriptionKey: "Modul enkripsi belum siap."])
            completion(.failure(err))
            return
        }

        crypto.keyVerificationManager.requestVerificationByToDevice(
            withUserId: userId,
            deviceIds: nil,
            methods: [MXKeyVerificationMethodSAS],
            success: { _ in
                DispatchQueue.main.async {
                    completion(.success(()))
                }
            },
            failure: { error in
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        )
    }

    func restoreBackup(recoveryKeyOrPassphrase: String, isRecoveryKey: Bool, completion: @escaping (Result<(UInt, UInt), Error>) -> Void) {
        guard let backup = session?.crypto?.backup,
              let version = backup.keyBackupVersion else {
            let err = NSError(domain: "Chats", code: -4, userInfo: [NSLocalizedDescriptionKey: "Key backup tidak ditemukan di server."])
            completion(.failure(err))
            return
        }

        let successBlock: (UInt, UInt) -> Void = { total, imported in
            DispatchQueue.main.async {
                completion(.success((total, imported)))
            }
        }
        let failureBlock: (Error) -> Void = { error in
            DispatchQueue.main.async {
                completion(.failure(error))
            }
        }

        if isRecoveryKey {
            _ = backup.restore(version, withRecoveryKey: recoveryKeyOrPassphrase, room: nil, session: nil, success: successBlock, failure: failureBlock)
        } else {
            _ = backup.restore(version, withPassword: recoveryKeyOrPassphrase, room: nil, session: nil, success: successBlock, failure: failureBlock)
        }
    }

    // MARK: - Mulai Chat WhatsApp Baru via Bridge Beeper (@whatsappbot)

    func startWhatsAppChat(phoneNumber rawPhone: String, completion: @escaping (Result<MXRoom, Error>) -> Void) {
        guard let session = session else {
            completion(.failure(NSError(domain: "Chats", code: -5, userInfo: [NSLocalizedDescriptionKey: "Sesi belum siap."])))
            return
        }

        let normalized = normalizePhoneNumber(rawPhone)
        guard normalized.count >= 8 else {
            completion(.failure(NSError(domain: "Chats", code: -6, userInfo: [NSLocalizedDescriptionKey: "Nomor WhatsApp tidak valid. Gunakan format +628... atau 08..."])))
            return
        }

        let suffix = restClient?.homeserverSuffix ?? ":beeper.com"
        let botUserId = "@whatsappbot\(suffix)"

        let sendPMCommand: (MXRoom) -> Void = { [weak self] botRoom in
            var localEcho: MXEvent?
            botRoom.sendTextMessage("pm \(normalized)", formattedText: nil, threadId: nil, localEcho: &localEcho) { sendResp in
                DispatchQueue.main.async {
                    switch sendResp {
                    case .success:
                        // Beri jeda singkat agar portal room baru masuk via /sync, atau buka botRoom bila belum muncul
                        self?.waitForNewWhatsAppPortalRoom(orFallbackTo: botRoom, completion: completion)
                    case .failure(let error):
                        completion(.failure(error))
                    }
                }
            }
        }

        if let existingBotRoom = findDirectRoom(withUserId: botUserId) {
            sendPMCommand(existingBotRoom)
            return
        }

        let params: [String: Any] = [
            "invite": [botUserId],
            "is_direct": true,
            "preset": "trusted_private_chat"
        ]
        session.createRoom(parameters: params) { response in
            DispatchQueue.main.async {
                switch response {
                case .success(let room):
                    sendPMCommand(room)
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
    }

    private func findDirectRoom(withUserId userId: String) -> MXRoom? {
        guard let session = session else { return nil }
        if let directIds = session.directRooms?[userId] {
            for id in directIds {
                if let room = session.room(withRoomId: id), room.summary?.membership == .join {
                    return room
                }
            }
        }
        return session.rooms.first {
            $0.summary?.isDirect == true && $0.summary?.directUserId == userId && $0.summary?.membership == .join
        }
    }

    private func waitForNewWhatsAppPortalRoom(orFallbackTo botRoom: MXRoom, completion: @escaping (Result<MXRoom, Error>) -> Void) {
        guard let session = session else {
            completion(.success(botRoom))
            return
        }

        let existingIds = Set(session.rooms.map { $0.roomId })
        var didComplete = false
        var observer: NSObjectProtocol?

        let finishWithRoom: (MXRoom) -> Void = { room in
            guard !didComplete else { return }
            didComplete = true
            if let obs = observer {
                NotificationCenter.default.removeObserver(obs)
            }
            completion(.success(room))
        }

        observer = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.mxSessionDidSync,
            object: nil,
            queue: .main
        ) { _ in
            var matchedRoom: MXRoom?
            for room in session.rooms {
                if existingIds.contains(room.roomId) || room.roomId == botRoom.roomId {
                    continue
                }
                let membership = room.summary?.membership
                if membership == .join || membership == .invite {
                    matchedRoom = room
                    break
                }
            }
            guard let newRoom = matchedRoom else { return }

            if newRoom.summary?.membership == .invite {
                session.joinRoom(newRoom.roomId) { (joinResp: MXResponse<MXRoom>) in
                    DispatchQueue.main.async {
                        if case .success(let joined) = joinResp {
                            finishWithRoom(joined)
                        } else {
                            finishWithRoom(botRoom)
                        }
                    }
                }
            } else {
                finishWithRoom(newRoom)
            }
        }

        // Timeout 4.5 detik: jika bridge lambat / butuh konfirmasi di chat bot, buka chat bot agar terlihat responnya
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            finishWithRoom(botRoom)
        }
    }

    private func normalizePhoneNumber(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "+0123456789")
        let filtered = raw.unicodeScalars.filter { allowed.contains($0) }
        var result = String(String.UnicodeScalarView(filtered))
        if result.hasPrefix("0") {
            result = "+62" + result.dropFirst()
        } else if !result.hasPrefix("+") && !result.isEmpty {
            result = "+" + result
        }
        return result
    }

    // MARK: - Room List Filtering & Formatting

    func filteredChatRooms(searchQuery: String = "") -> [MXRoom] {
        guard let session = session else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let filtered = session.rooms.filter { room in
            guard let summary = room.summary else { return false }

            if summary.membership != .join && summary.membership != .invite {
                return false
            }
            if summary.hiddenFromUser || summary.isConferenceUserRoom {
                return false
            }
            if Theme.hideSpaces && summary.roomType == .space {
                return false
            }
            if Theme.hideEmptyRooms && summary.lastMessage == nil && summary.membership != .invite {
                return false
            }

            if !query.isEmpty {
                let name = displayName(for: room).lowercased()
                let preview = lastMessagePreview(for: room).lowercased()
                return name.contains(query) || preview.contains(query)
            }
            return true
        }

        return filtered.sorted { lhs, rhs in
            let t1 = lhs.summary?.lastMessage?.originServerTs ?? 0
            let t2 = rhs.summary?.lastMessage?.originServerTs ?? 0
            if t1 != t2 {
                return t1 > t2
            }
            return displayName(for: lhs) < displayName(for: rhs)
        }
    }

    func displayName(for room: MXRoom) -> String {
        if let name = room.summary?.displayname?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        return room.roomId
    }

    func lastMessagePreview(for room: MXRoom) -> String {
        guard let summary = room.summary else { return "" }
        if summary.membership == .invite {
            return "Undangan obrolan baru"
        }
        if let last = summary.lastMessage {
            if let text = last.text, !text.isEmpty {
                return text
            }
            if last.isEncrypted {
                return "Pesan terenkripsi (perlu verifikasi)"
            }
        }
        return "Belum ada pesan"
    }

    // MARK: - Media Download (Gambar, Video, Voice Note — Plain & Encrypted)

    func loadImage(for event: MXEvent, completion: @escaping (UIImage?) -> Void) {
        let cacheKey = (event.eventId ?? UUID().uuidString) as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            completion(cached)
            return
        }

        loadMediaFile(for: event) { [weak self] fileURL in
            guard let fileURL = fileURL, let image = UIImage(contentsOfFile: fileURL.path) else {
                completion(nil)
                return
            }
            self?.imageCache.setObject(image, forKey: cacheKey)
            completion(image)
        }
    }

    func loadMediaFile(for event: MXEvent, preferredExtension: String? = nil, completion: @escaping (URL?) -> Void) {
        let cacheKey = (event.eventId ?? UUID().uuidString) as NSString
        if let cachedURL = mediaURLCache.object(forKey: cacheKey),
           FileManager.default.fileExists(atPath: cachedURL.path ?? "") {
            completion(cachedURL as URL)
            return
        }

        guard let mediaManager = session?.mediaManager else {
            completion(nil)
            return
        }

        let content = event.content ?? [:]
        let folder = "ChatsMedia"
        let infoDict = content["info"] as? [String: Any]
        let mimeType = (infoDict?["mimetype"] as? String) ?? defaultMimeType(for: content["msgtype"] as? String)

        let finishWithPath: (String) -> Void = { [weak self] rawPath in
            var finalURL = URL(fileURLWithPath: rawPath)
            if let ext = preferredExtension, finalURL.pathExtension.lowercased() != ext.lowercased() {
                let targetURL = finalURL.deletingPathExtension().appendingPathExtension(ext)
                if !FileManager.default.fileExists(atPath: targetURL.path) {
                    try? FileManager.default.copyItem(at: finalURL, to: targetURL)
                }
                if FileManager.default.fileExists(atPath: targetURL.path) {
                    finalURL = targetURL
                }
            }
            self?.mediaURLCache.setObject(finalURL as NSURL, forKey: cacheKey)
            DispatchQueue.main.async {
                completion(finalURL)
            }
        }

        if let fileDict = content["file"] as? [AnyHashable: Any],
           let encryptedFile = MXEncryptedContentFile(fromJSON: fileDict) {
            mediaManager.downloadEncryptedMedia(
                fromMatrixContentFile: encryptedFile,
                mimeType: mimeType,
                inFolder: folder,
                success: { path in
                    if let path = path {
                        finishWithPath(path)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                },
                failure: { _ in
                    DispatchQueue.main.async { completion(nil) }
                }
            )
            return
        }

        if let mxcUrl = content["url"] as? String, !mxcUrl.isEmpty {
            mediaManager.downloadMedia(
                fromMatrixContentURI: mxcUrl,
                withType: mimeType,
                inFolder: folder,
                success: { path in
                    if let path = path {
                        finishWithPath(path)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                },
                failure: { _ in
                    DispatchQueue.main.async { completion(nil) }
                }
            )
            return
        }

        completion(nil)
    }

    // MARK: - View-Once Helpers

    func isViewOnceEvent(_ event: MXEvent) -> Bool {
        let content = event.content ?? [:]
        if (content["view_once"] as? Bool) == true || (content["com.beeper.view_once"] as? Bool) == true {
            return true
        }
        if let rel = content["com.beeper.disappearing"] as? [String: Any], !rel.isEmpty {
            return true
        }
        return false
    }

    func hasOpenedViewOnce(eventId: String?) -> Bool {
        guard let eventId = eventId else { return false }
        let opened = UserDefaults.standard.stringArray(forKey: openedViewOnceKey) ?? []
        return opened.contains(eventId)
    }

    func markViewOnceOpened(eventId: String?) {
        guard let eventId = eventId else { return }
        var opened = UserDefaults.standard.stringArray(forKey: openedViewOnceKey) ?? []
        if !opened.contains(eventId) {
            opened.append(eventId)
            UserDefaults.standard.set(opened, forKey: openedViewOnceKey)
        }
    }

    // MARK: - Helpers

    private func defaultMimeType(for msgType: String?) -> String {
        switch msgType {
        case "m.image": return "image/jpeg"
        case "m.video": return "video/mp4"
        case "m.audio": return "audio/mp4"
        default: return "application/octet-stream"
        }
    }

    private func normalizeHomeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "https://matrix.beeper.com"
        }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        if trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}
