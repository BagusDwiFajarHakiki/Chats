import UIKit
import MatrixSDK

extension Notification.Name {
    static let matrixRoomsUpdated = Notification.Name("ChatsMatrixRoomsUpdated")
    static let matrixSessionStateChanged = Notification.Name("ChatsMatrixSessionStateChanged")
    static let matrixVerificationUpdated = Notification.Name("ChatsMatrixVerificationUpdated")
    static let matrixKeysRestored = Notification.Name("ChatsMatrixKeysRestored")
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
    private var resolvedAvatarUrls: [String: String] = [:]
    private var failedAvatarUsers = Set<String>()
    private var inFlightAvatarRooms = Set<String>()
    private var cachedLastPreviews: [String: String] = [:]
    private var resetSummaryAttempted = Set<String>()
    private var roomsUpdateWorkItem: DispatchWorkItem?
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
                let filter = MXFilterJSONModel.syncFilterForLazyLoading(withMessageLimit: 20)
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
            configureUnverifiedDevicePolicy()
            ChatPreferences.shared.syncFromServerAccountData(session)
            ChatPreferences.shared.syncPushRulesUpdated(session)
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
        ChatPreferences.shared.clearAll()
        imageCache.removeAllObjects()
        mediaURLCache.removeAllObjects()
        resolvedAvatarUrls.removeAll()
        failedAvatarUsers.removeAll()
        inFlightAvatarRooms.removeAll()
        cachedLastPreviews.removeAll()
        resetSummaryAttempted.removeAll()
        NotificationCenter.default.post(name: .matrixDidLogout, object: nil)
    }

    private func teardownSessionOnly() {
        roomsUpdateWorkItem?.cancel()
        roomsUpdateWorkItem = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        activeSASTransaction = nil
        session?.close()
        session = nil
        restClient = nil
    }

    private func scheduleRoomsUpdatedNotification() {
        roomsUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.cachedLastPreviews.removeAll()
            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
        }
        roomsUpdateWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: item)
    }

    // MARK: - Observers & Verification

    private func registerSDKObservers() {
        let nc = NotificationCenter.default

        let syncObs = nc.addObserver(forName: NSNotification.Name.mxSessionDidSync, object: nil, queue: .main) { [weak self] _ in
            ChatPreferences.shared.syncFromServerAccountData(self?.session)
            self?.scheduleRoomsUpdatedNotification()
        }

        let summaryObs = nc.addObserver(forName: NSNotification.Name.mxRoomSummaryDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRoomsUpdatedNotification()
        }

        let decryptObs = nc.addObserver(forName: NSNotification.Name.mxEventDidDecrypt, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRoomsUpdatedNotification()
        }

        let stateObs = nc.addObserver(forName: NSNotification.Name.mxSessionStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.configureUnverifiedDevicePolicy()
            nc.post(name: .matrixSessionStateChanged, object: nil)
        }

        let accountDataObs = nc.addObserver(forName: NSNotification.Name.mxSessionAccountDataDidChange, object: nil, queue: .main) { [weak self] _ in
            ChatPreferences.shared.syncFromServerAccountData(self?.session)
            self?.scheduleRoomsUpdatedNotification()
        }

        let pushRulesObs = nc.addObserver(forName: Notification.Name(kMXNotificationCenterDidUpdateRules), object: nil, queue: .main) { [weak self] _ in
            ChatPreferences.shared.syncPushRulesUpdated(self?.session)
            self?.scheduleRoomsUpdatedNotification()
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

        observers = [syncObs, summaryObs, decryptObs, stateObs, accountDataObs, pushRulesObs, newReqObs, newTxObs, txChangedObs]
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

    func configureUnverifiedDevicePolicy(for room: MXRoom? = nil) {
        guard let crypto = session?.crypto else { return }
        if crypto.warnOnUnknowDevices {
            crypto.warnOnUnknowDevices = false
        }
        if crypto.globalBlacklistUnverifiedDevices {
            crypto.globalBlacklistUnverifiedDevices = false
        }
        if let roomId = room?.roomId, crypto.isBlacklistUnverifiedDevices(inRoom: roomId) {
            crypto.setBlacklistUnverifiedDevicesInRoom(roomId, blacklist: false)
        }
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

    // MARK: - Pemulihan Kunci (SSSS / Recovery Service + Key Backup Server)

    func restoreBackup(recoveryKeyOrPassphrase: String, isRecoveryKey: Bool, completion: @escaping (Result<String, Error>) -> Void) {
        guard let crypto = session?.crypto else {
            let err = NSError(domain: "Chats", code: -4, userInfo: [NSLocalizedDescriptionKey: "Modul enkripsi belum aktif. Tunggu sinkronisasi selesai."])
            completion(.failure(err))
            return
        }

        let trimmedSecret = recoveryKeyOrPassphrase.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Coba SSSS / RecoveryService terlebih dahulu (format standar Beeper Recovery Code)
        if let recoveryService = crypto.recoveryService, recoveryService.hasRecovery() {
            let runRecovery: (Data) -> Void = { [weak self] privateKey in
                recoveryService.recoverSecrets(
                    nil,
                    withPrivateKey: privateKey,
                    recoverServices: true,
                    success: { _ in
                        CredentialStore.saveRecoveryKey(trimmedSecret)
                        _ = crypto.backup?.forceRefresh(nil, failure: nil)
                        DispatchQueue.main.async {
                            self?.cachedLastPreviews.removeAll()
                            self?.resetSummaryAttempted.removeAll()
                            NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                            completion(.success("Kunci keamanan & cadangan pesan Beeper berhasil dipulihkan!"))
                        }
                        self?.restoreLatestKeyBackupDirectly(crypto: crypto, secret: trimmedSecret, isRecoveryKey: isRecoveryKey)
                    },
                    failure: { [weak self] error in
                        // Jika SSSS gagal, tetap coba fallback langsung ke KeyBackup di server
                        self?.restoreFromServerKeyBackup(crypto: crypto, secret: trimmedSecret, isRecoveryKey: isRecoveryKey, fallbackError: error, completion: completion)
                    }
                )
            }

            if isRecoveryKey {
                do {
                    let pk = try recoveryService.privateKey(fromRecoveryKey: trimmedSecret)
                    runRecovery(pk)
                    return
                } catch {
                    // Coba fallback ke server key backup langsung
                    restoreFromServerKeyBackup(crypto: crypto, secret: trimmedSecret, isRecoveryKey: true, fallbackError: error, completion: completion)
                    return
                }
            } else {
                recoveryService.privateKey(
                    fromPassphrase: trimmedSecret,
                    success: { pk in
                        runRecovery(pk)
                    },
                    failure: { [weak self] error in
                        self?.restoreFromServerKeyBackup(crypto: crypto, secret: trimmedSecret, isRecoveryKey: false, fallbackError: error, completion: completion)
                    }
                )
                return
            }
        }

        // 2. Fallback langsung cek /room_keys/version di server (jika SSSS belum tersinkron atau tidak dipakai)
        restoreFromServerKeyBackup(crypto: crypto, secret: trimmedSecret, isRecoveryKey: isRecoveryKey, fallbackError: nil, completion: completion)
    }

    private func restoreLatestKeyBackupDirectly(crypto: MXCrypto, secret: String, isRecoveryKey: Bool) {
        guard let backup = crypto.backup else { return }
        _ = backup.version(nil, success: { version in
            guard let version = version else { return }
            if isRecoveryKey {
                _ = backup.restore(version, withRecoveryKey: secret, room: nil, session: nil, success: { _, _ in
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    }
                }, failure: { _ in })
            } else {
                _ = backup.restore(version, withPassword: secret, room: nil, session: nil, success: { _, _ in
                    DispatchQueue.main.async {
                        NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    }
                }, failure: { _ in })
            }
        }, failure: { _ in })
    }

    private func restoreFromServerKeyBackup(
        crypto: MXCrypto,
        secret: String,
        isRecoveryKey: Bool,
        fallbackError: Error?,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        guard let backup = crypto.backup else {
            let err = fallbackError ?? NSError(domain: "Chats", code: -4, userInfo: [NSLocalizedDescriptionKey: "Key backup tidak tersedia."])
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        _ = backup.version(nil, success: { version in
            guard let version = version else {
                let err = fallbackError ?? NSError(domain: "Chats", code: -4, userInfo: [NSLocalizedDescriptionKey: "Server belum memiliki key backup. Coba verifikasi emoji dari aplikasi Beeper utama."])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }

            let onSuccess: (UInt, UInt) -> Void = { [weak self] total, imported in
                CredentialStore.saveRecoveryKey(secret)
                _ = backup.forceRefresh(nil, failure: nil)
                DispatchQueue.main.async {
                    self?.cachedLastPreviews.removeAll()
                    self?.resetSummaryAttempted.removeAll()
                    NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                    completion(.success("Berhasil memulihkan \(imported) dari \(total) kunci pesan."))
                }
            }
            let onFailure: (Error) -> Void = { error in
                DispatchQueue.main.async { completion(.failure(error)) }
            }

            if isRecoveryKey {
                _ = backup.restore(version, withRecoveryKey: secret, room: nil, session: nil, success: onSuccess, failure: onFailure)
            } else {
                _ = backup.restore(version, withPassword: secret, room: nil, session: nil, success: onSuccess, failure: onFailure)
            }
        }, failure: { error in
            DispatchQueue.main.async { completion(.failure(fallbackError ?? error)) }
        })
    }

    // MARK: - Room List Filtering (Pinned, Archived, Muted, Hidden)

    func activeChatRooms(searchQuery: String = "") -> [MXRoom] {
        return filteredRooms(archivedOnly: false, searchQuery: searchQuery)
    }

    func archivedChatRooms(searchQuery: String = "") -> [MXRoom] {
        return filteredRooms(archivedOnly: true, searchQuery: searchQuery)
    }

    private func filteredRooms(archivedOnly: Bool, searchQuery: String) -> [MXRoom] {
        guard let session = session else { return [] }
        let prefs = ChatPreferences.shared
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

            let lastTs = summary.lastMessage?.originServerTs ?? 0
            if prefs.isHidden(room.roomId, lastMessageTs: lastTs) {
                return false
            }

            let isArchived = prefs.isArchived(room, lastMessageTs: lastTs)
            if archivedOnly != isArchived {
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
            let p1 = !archivedOnly && prefs.isPinned(lhs)
            let p2 = !archivedOnly && prefs.isPinned(rhs)
            if p1 != p2 {
                return p1 && !p2
            }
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
            if let attr = last.attributedText?.string, !attr.isEmpty {
                return attr
            }
        }
        if let cached = cachedLastPreviews[room.roomId] {
            return cached
        }
        // Cari pesan terbaru yang sudah tersimpan & terdekripsi di store lokal
        if let enumerator = room.enumeratorForStoredMessages {
            var checked = 0
            while checked < 15, let event = enumerator.nextEvent {
                checked += 1
                if event.eventType == .roomMessage && !event.isRedactedEvent() && !event.isEdit() {
                    let preview = formatEventPreview(event)
                    cachedLastPreviews[room.roomId] = preview
                    return preview
                }
            }
        }
        if let last = summary.lastMessage, last.isEncrypted {
            if !resetSummaryAttempted.contains(room.roomId) {
                resetSummaryAttempted.insert(room.roomId)
                _ = summary.resetLastMessage({}, failure: { _ in }, commit: true)
            }
            return "Pesan terenkripsi"
        }
        return "Belum ada pesan"
    }

    private func formatEventPreview(_ event: MXEvent) -> String {
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let body = (content["body"] as? String) ?? ""
        switch msgType {
        case "m.image": return "📷 Foto"
        case "m.audio": return "🎤 Pesan suara"
        case "m.video": return "🎬 Video"
        case "m.file": return "📎 \(body.isEmpty ? "Berkas" : body)"
        default: return body.isEmpty ? "Pesan" : body
        }
    }

    // MARK: - Forward Message

    func forward(event: MXEvent, to targetRoom: MXRoom, completion: @escaping (Result<Void, Error>) -> Void) {
        configureUnverifiedDevicePolicy(for: targetRoom)
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let body = (content["body"] as? String) ?? ""

        if msgType == "m.image" {
            loadImage(for: event) { image in
                guard let image = image, let data = image.jpegData(compressionQuality: 0.8) else {
                    completion(.failure(NSError(domain: "Chats", code: -8, userInfo: [NSLocalizedDescriptionKey: "Gagal memuat gambar untuk diteruskan."])))
                    return
                }
                var localEcho: MXEvent?
                targetRoom.sendImage(data: data, size: image.size, mimeType: "image/jpeg", thumbnail: nil, blurhash: nil, threadId: nil, localEcho: &localEcho) { resp in
                    DispatchQueue.main.async {
                        switch resp {
                        case .success: completion(.success(()))
                        case .failure(let err): completion(.failure(err))
                        }
                    }
                }
            }
            return
        }

        if msgType == "m.video" {
            loadMediaFile(for: event, preferredExtension: "mp4") { url in
                guard let url = url else {
                    completion(.failure(NSError(domain: "Chats", code: -9, userInfo: [NSLocalizedDescriptionKey: "Gagal memuat video untuk diteruskan."])))
                    return
                }
                var localEcho: MXEvent?
                targetRoom.sendVideo(localURL: url, thumbnail: nil, threadId: nil, localEcho: &localEcho) { resp in
                    DispatchQueue.main.async {
                        switch resp {
                        case .success: completion(.success(()))
                        case .failure(let err): completion(.failure(err))
                        }
                    }
                }
            }
            return
        }

        if msgType == "m.audio" {
            loadMediaFile(for: event, preferredExtension: "m4a") { url in
                guard let url = url else {
                    completion(.failure(NSError(domain: "Chats", code: -10, userInfo: [NSLocalizedDescriptionKey: "Gagal memuat pesan suara untuk diteruskan."])))
                    return
                }
                let durMs = UInt((content["info"] as? [String: Any])?["duration"] as? Int ?? 1000)
                var localEcho: MXEvent?
                targetRoom.sendVoiceMessage(localURL: url, mimeType: "audio/mp4", duration: durMs, samples: nil, threadId: nil, localEcho: &localEcho) { resp in
                    DispatchQueue.main.async {
                        switch resp {
                        case .success: completion(.success(()))
                        case .failure(let err): completion(.failure(err))
                        }
                    }
                }
            }
            return
        }

        guard !body.isEmpty else {
            completion(.failure(NSError(domain: "Chats", code: -11, userInfo: [NSLocalizedDescriptionKey: "Pesan kosong tidak dapat diteruskan."])))
            return
        }

        var localEcho: MXEvent?
        targetRoom.sendTextMessage(body, formattedText: nil, threadId: nil, localEcho: &localEcho) { resp in
            DispatchQueue.main.async {
                switch resp {
                case .success: completion(.success(()))
                case .failure(let err): completion(.failure(err))
                }
            }
        }
    }

    // MARK: - Media Download (Avatar, Gambar, Video, Voice Note — Plain & Encrypted)

    func cachedAvatar(for room: MXRoom) -> UIImage? {
        if let mxcUrl = room.summary?.avatar, !mxcUrl.isEmpty,
           let img = imageCache.object(forKey: ("avatar_" + mxcUrl) as NSString) {
            return img
        }
        if let resolved = resolvedAvatarUrls[room.roomId],
           let img = imageCache.object(forKey: ("avatar_" + resolved) as NSString) {
            return img
        }
        return nil
    }

    func loadAvatar(for room: MXRoom, completion: @escaping (UIImage?) -> Void) {
        if let cached = cachedAvatar(for: room) {
            completion(cached)
            return
        }

        if let mxcUrl = room.summary?.avatar, !mxcUrl.isEmpty {
            resolvedAvatarUrls[room.roomId] = mxcUrl
            downloadAvatar(from: mxcUrl, roomId: room.roomId, completion: completion)
            return
        }

        if let resolved = resolvedAvatarUrls[room.roomId], !resolved.isEmpty {
            downloadAvatar(from: resolved, roomId: room.roomId, completion: completion)
            return
        }

        if let directUserId = room.summary?.directUserId {
            if let userAvatar = session?.user(withUserId: directUserId)?.avatarUrl, !userAvatar.isEmpty {
                resolvedAvatarUrls[room.roomId] = userAvatar
                downloadAvatar(from: userAvatar, roomId: room.roomId, completion: completion)
                return
            }
            if failedAvatarUsers.contains(directUserId) || inFlightAvatarRooms.contains(room.roomId) {
                completion(nil)
                return
            }
            if let restClient = restClient {
                inFlightAvatarRooms.insert(room.roomId)
                restClient.avatarUrl(forUser: directUserId) { [weak self] (response: MXResponse<URL>) in
                    self?.inFlightAvatarRooms.remove(room.roomId)
                    if let urlStr = response.value?.absoluteString, !urlStr.isEmpty {
                        self?.resolvedAvatarUrls[room.roomId] = urlStr
                        self?.downloadAvatar(from: urlStr, roomId: room.roomId, completion: completion)
                    } else {
                        self?.failedAvatarUsers.insert(directUserId)
                        DispatchQueue.main.async { completion(nil) }
                    }
                }
                return
            }
        }

        completion(nil)
    }

    private func downloadAvatar(from mxcUrl: String, roomId: String, completion: @escaping (UIImage?) -> Void) {
        let cacheKey = ("avatar_" + mxcUrl) as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            completion(cached)
            return
        }
        guard let mediaManager = session?.mediaManager else {
            completion(nil)
            return
        }
        mediaManager.downloadMedia(
            fromMatrixContentURI: mxcUrl,
            withType: "image/jpeg",
            inFolder: "ChatsAvatars",
            success: { [weak self] path in
                guard let path = path else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    let image = UIImage(contentsOfFile: path)
                    DispatchQueue.main.async {
                        if let image = image {
                            self?.imageCache.setObject(image, forKey: cacheKey)
                        }
                        completion(image)
                    }
                }
            },
            failure: { _ in
                DispatchQueue.main.async { completion(nil) }
            }
        )
    }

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
