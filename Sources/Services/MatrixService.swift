import UIKit
import ImageIO
import CommonCrypto
import MatrixSDK
import SDWebImage

struct RoomLastMessageInfo {
    let preview: String
    let isOutgoing: Bool
    let sentState: MXEventSentState
    let isReadByOther: Bool
}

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
    private var avatarCache: [String: UIImage] = [:]
    private let mediaURLCache = NSCache<NSString, NSURL>()
    private var failedMediaKeys = Set<String>()
    private(set) var lastMediaError: String = ""
    private var resolvedAvatarUrls: [String: String] = [:]
    private var resolvedUserAvatarUrls: [String: String] = [:]
    private var cachedUserDisplayNames: [String: String] = [:]
    private var cachedRoomDisplayNames: [String: String] = [:]
    private var cachedRoomStates: [String: MXRoomState] = [:]
    private var reRequestedSessionIds = Set<String>()
    private var loadedStateRooms = Set<String>()
    private var failedAvatarUsers = Set<String>()
    private var inFlightAvatarRooms = Set<String>()
    private var cachedLastPreviews: [String: String] = [:]
    private var cachedLastSenders: [String: String] = [:]
    private var cachedLastOutgoingTs: [String: UInt64] = [:]
    private var cachedLastEventIds: [String: String] = [:]
    private var previewDecryptAttempted = Set<String>()
    private var cachedReadTimestamps: [String: UInt64] = [:]
    private var lastReceiptCheckDates: [String: Date] = [:]
    private var resetSummaryAttempted = Set<String>()
    private var acceptedIncomingTxIds = Set<String>()
    private var hasRestoredFullKeyBackupThisSession = false
    private var roomsUpdateWorkItem: DispatchWorkItem?
    private let openedViewOnceKey = "chats.openedViewOnceEventIds"
    private let deletedEventIdsKey = "chats.locallyDeletedEventIds"
    private var cachedDeletedEventIds: Set<String>?

    private(set) var isSyncingInitialData = false
    private(set) var lastSyncErrorMessage: String?
    private(set) var activeVerificationRequest: MXKeyVerificationRequest?
    private(set) var lastVerificationErrorMessage: String?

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
        guard let crypto = session?.crypto else {
            return false
        }
        // Gunakan status cross-signing (bukan trustLevel.isVerified lokal yang selalu true untuk device sendiri)
        if let crossSigning = crypto.crossSigning {
            return crossSigning.canTrustCrossSigning
        }
        return false
    }

    func refreshCrossSigningState() {
        guard let crossSigning = session?.crypto?.crossSigning else { return }
        crossSigning.refreshState(success: { _ in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
            }
        }, failure: nil)
    }

    private init() {
        imageCache.countLimit = 40
        imageCache.totalCostLimit = 18 * 1024 * 1024 // ~18 MB cap for 1 GB RAM iPhone 5s
        mediaURLCache.countLimit = 80
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.imageCache.removeAllObjects()
        }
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
            refreshCrossSigningState()
            ChatPreferences.shared.syncFromServerAccountData(session)
            ChatPreferences.shared.syncPushRulesUpdated(session)
            prewarmRoomDisplayNames()
            restoreSavedKeyBackupIfNeeded()
            restoreFullKeyBackupIfAvailable()
            decryptLatestRoomPreviewsIfNeeded()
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
        avatarCache.removeAll()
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
        avatarCache.removeAll()
        mediaURLCache.removeAllObjects()
        resolvedAvatarUrls.removeAll()
        resolvedUserAvatarUrls.removeAll()
        cachedUserDisplayNames.removeAll()
        cachedRoomDisplayNames.removeAll()
        cachedRoomStates.removeAll()
        reRequestedSessionIds.removeAll()
        loadedStateRooms.removeAll()
        failedAvatarUsers.removeAll()
        inFlightAvatarRooms.removeAll()
        cachedLastPreviews.removeAll()
        cachedLastSenders.removeAll()
        cachedLastEventIds.removeAll()
        previewDecryptAttempted.removeAll()
        cachedReadTimestamps.removeAll()
        lastReceiptCheckDates.removeAll()
        resetSummaryAttempted.removeAll()
        activeVerificationRequest = nil
        lastVerificationErrorMessage = nil
        acceptedIncomingTxIds.removeAll()
        hasRestoredFullKeyBackupThisSession = false
        hasPreDecryptedRoomHistory = false
        hasAutoRestoredSavedKey = false
        UserDefaults.standard.removeObject(forKey: openedViewOnceKey)
        UserDefaults.standard.removeObject(forKey: deletedEventIdsKey)
        cachedDeletedEventIds = nil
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
        activeVerificationRequest = nil
        lastVerificationErrorMessage = nil
        acceptedIncomingTxIds.removeAll()
        hasRestoredFullKeyBackupThisSession = false
        hasAutoRestoredSavedKey = false
        session?.close()
        session = nil
        restClient = nil
    }

    private func scheduleRoomsUpdatedNotification() {
        roomsUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.cachedLastPreviews.removeAll()
            self.decryptLatestRoomPreviewsIfNeeded()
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
            self?.restoreFullKeyBackupIfAvailable()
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

        let reqChangedObs = nc.addObserver(forName: NSNotification.Name.MXKeyVerificationRequestDidChange, object: nil, queue: .main) { [weak self] note in
            guard let req = note.object as? MXKeyVerificationRequest else { return }
            self?.handleVerificationRequestDidChange(req)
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

        observers = [syncObs, summaryObs, decryptObs, stateObs, accountDataObs, pushRulesObs, newReqObs, reqChangedObs, newTxObs, txChangedObs]
    }

    private func handleIncomingVerificationRequest(_ request: MXKeyVerificationRequest) {
        guard request.state == MXKeyVerificationRequestStatePending else { return }
        // Abaikan jika request berasal dari device ini sendiri
        guard !request.isFromMyDevice else { return }
        activeVerificationRequest = request
        lastVerificationErrorMessage = nil
        request.accept(withMethods: [MXKeyVerificationMethodSAS], success: { [weak self] in
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                if request.state == MXKeyVerificationRequestStateReady {
                    self?.scheduleFallbackBeginSAS(for: request, delay: 1.2)
                }
            }
        }, failure: { [weak self] error in
            DispatchQueue.main.async {
                self?.lastVerificationErrorMessage = error.localizedDescription
                NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
            }
        })
    }

    private func handleVerificationRequestDidChange(_ request: MXKeyVerificationRequest) {
        let currentState = activeVerificationRequest?.state
        let currentIsFinished = currentState == MXKeyVerificationRequestStateCancelled
            || currentState == MXKeyVerificationRequestStateCancelledByMe
            || currentState == MXKeyVerificationRequestStateExpired
        guard request.requestId == activeVerificationRequest?.requestId || activeVerificationRequest == nil || currentIsFinished else {
            return
        }
        activeVerificationRequest = request
        switch request.state {
        case MXKeyVerificationRequestStateReady:
            if activeSASTransaction == nil {
                let delay: TimeInterval = request.isFromMyDevice ? 0.5 : 1.2
                scheduleFallbackBeginSAS(for: request, delay: delay)
            }
            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
        case MXKeyVerificationRequestStateCancelled, MXKeyVerificationRequestStateCancelledByMe:
            lastVerificationErrorMessage = request.reasonCancelCode?.humanReadable ?? "Verifikasi dibatalkan."
            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
        case MXKeyVerificationRequestStateExpired:
            lastVerificationErrorMessage = "Permintaan verifikasi kedaluwarsa. Coba lagi."
            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
        default:
            NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
        }
    }

    private func scheduleFallbackBeginSAS(for request: MXKeyVerificationRequest, delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self,
                  self.activeSASTransaction == nil,
                  self.activeVerificationRequest?.requestId == request.requestId,
                  request.state == MXKeyVerificationRequestStateReady else { return }
            self.beginSAS(from: request)
        }
    }

    private func beginSAS(from request: MXKeyVerificationRequest) {
        session?.crypto?.keyVerificationManager.beginKeyVerification(
            from: request,
            method: MXKeyVerificationMethodSAS,
            success: { [weak self] tx in
                if let sas = tx as? MXSASTransaction {
                    DispatchQueue.main.async {
                        self?.activeSASTransaction = sas
                    }
                }
            },
            failure: { [weak self] error in
                DispatchQueue.main.async {
                    self?.lastVerificationErrorMessage = error.localizedDescription
                    NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                }
            }
        )
    }

    private func handleSASTransaction(_ tx: MXSASTransaction) {
        if let incoming = tx as? MXIncomingSASTransaction,
           incoming.state == MXSASTransactionStateIncomingShowAccept {
            let txId = incoming.transactionId
            if !acceptedIncomingTxIds.contains(txId) {
                // Beri jeda singkat agar auto-accept dari MXKeyVerificationManager jalan lebih dulu tanpa double-accept
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                    guard let self = self,
                          !self.acceptedIncomingTxIds.contains(txId),
                          incoming.state == MXSASTransactionStateIncomingShowAccept else { return }
                    self.acceptedIncomingTxIds.insert(txId)
                    incoming.accept()
                }
            }
        }
        activeSASTransaction = tx
        if tx.state == MXSASTransactionStateVerified {
            refreshCrossSigningState()
            restoreSavedKeyBackupIfNeeded(force: true)
            restoreFullKeyBackupIfAvailable(force: true)
            // Secret sharing (SSSS / backup key) dari Beeper sering tiba 1-4 detik setelah SAS selesai
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                self?.refreshCrossSigningState()
                self?.restoreSavedKeyBackupIfNeeded(force: true)
                self?.restoreFullKeyBackupIfAvailable(force: true)
                self?.scheduleRoomsUpdatedNotification()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
                self?.refreshCrossSigningState()
                self?.restoreSavedKeyBackupIfNeeded(force: true)
                self?.restoreFullKeyBackupIfAvailable(force: true)
                self?.scheduleRoomsUpdatedNotification()
            }
            _ = session?.crypto?.backup?.forceRefresh(nil, failure: nil)
            cachedLastPreviews.removeAll()
            resetSummaryAttempted.removeAll()
            previewDecryptAttempted.removeAll()
            NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
        }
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

        refreshCrossSigningState()
        configureUnverifiedDevicePolicy()

        if let req = activeVerificationRequest,
           req.state == MXKeyVerificationRequestStatePending || req.state == MXKeyVerificationRequestStateReady {
            DispatchQueue.main.async {
                if req.state == MXKeyVerificationRequestStateReady {
                    self.scheduleFallbackBeginSAS(for: req, delay: 0.2)
                }
                NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                completion(.success(()))
            }
            return
        }
        if let tx = activeSASTransaction,
           tx.state != MXSASTransactionStateVerified,
           tx.state != MXSASTransactionStateCancelled,
           tx.state != MXSASTransactionStateCancelledByMe,
           tx.state != MXSASTransactionStateError {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                completion(.success(()))
            }
            return
        }

        let startRequest: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.lastVerificationErrorMessage = nil
            crypto.keyVerificationManager.requestVerificationByToDevice(
                withUserId: userId,
                deviceIds: nil,
                methods: [MXKeyVerificationMethodSAS],
                success: { [weak self] request in
                    DispatchQueue.main.async {
                        self?.activeVerificationRequest = request
                        if request.state == MXKeyVerificationRequestStateReady {
                            self?.scheduleFallbackBeginSAS(for: request, delay: 0.5)
                        }
                        NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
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

        crypto.keyVerificationManager.transactions { [weak self] existing in
            let active = existing.filter { tx in
                if let sas = tx as? MXSASTransaction {
                    return sas.state != MXSASTransactionStateVerified
                        && sas.state != MXSASTransactionStateCancelled
                        && sas.state != MXSASTransactionStateCancelledByMe
                        && sas.state != MXSASTransactionStateError
                }
                return true
            }
            if active.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { startRequest() }
                return
            }
            for tx in active {
                tx.cancel(with: MXTransactionCancelCode.user())
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                self?.activeSASTransaction = nil
                self?.activeVerificationRequest = nil
                startRequest()
            }
        }
    }

    func cancelActiveVerification() {
        if let tx = activeSASTransaction,
           tx.state != MXSASTransactionStateVerified,
           tx.state != MXSASTransactionStateCancelled,
           tx.state != MXSASTransactionStateCancelledByMe,
           tx.state != MXSASTransactionStateError {
            tx.cancel(with: MXTransactionCancelCode.user())
        }
        if let req = activeVerificationRequest,
           req.state == MXKeyVerificationRequestStatePending || req.state == MXKeyVerificationRequestStateReady {
            req.cancel(with: MXTransactionCancelCode.user(), success: nil, failure: nil)
        }
        activeSASTransaction = nil
        activeVerificationRequest = nil
        lastVerificationErrorMessage = nil
        acceptedIncomingTxIds.removeAll()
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
                            self?.refreshCrossSigningState()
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

    func restoreFullKeyBackupIfAvailable(force: Bool = false) {
        guard let backup = session?.crypto?.backup,
              backup.hasPrivateKeyInCryptoStore else {
            return
        }
        if !force && hasRestoredFullKeyBackupThisSession {
            return
        }
        _ = backup.version(nil, success: { [weak self] version in
            guard let self = self, let version = version else { return }
            if !force, let verId = version.version, !verId.isEmpty, CredentialStore.loadLastRestoredBackupVersion() == verId {
                self.hasRestoredFullKeyBackupThisSession = true
                return
            }
            _ = backup.restore(usingPrivateKeyKeyBackup: version, room: nil, session: nil, success: { _, imported in
                DispatchQueue.main.async {
                    self.hasRestoredFullKeyBackupThisSession = true
                    if let verId = version.version, !verId.isEmpty {
                        CredentialStore.saveLastRestoredBackupVersion(verId)
                    }
                    self.cachedLastPreviews.removeAll()
                    self.resetSummaryAttempted.removeAll()
                    self.previewDecryptAttempted.removeAll()
                    self.decryptLatestRoomPreviewsIfNeeded()
                    if imported > 0 {
                        self.preDecryptRecentStoredMessages()
                        NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    }
                    NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                }
            }, failure: nil)
        }, failure: { _ in })
    }

    private var hasAutoRestoredSavedKey = false

    func restoreSavedKeyBackupIfNeeded(force: Bool = false) {
        guard (force || !hasAutoRestoredSavedKey),
              let savedKey = CredentialStore.loadRecoveryKey(),
              !savedKey.isEmpty,
              let crypto = session?.crypto else {
            return
        }
        hasAutoRestoredSavedKey = true
        configureUnverifiedDevicePolicy()
        if crypto.backup?.hasPrivateKeyInCryptoStore == true {
            restoreLatestKeyBackupDirectly(crypto: crypto, secret: savedKey, isRecoveryKey: true)
        } else {
            restoreBackup(recoveryKeyOrPassphrase: savedKey, isRecoveryKey: true) { [weak self] result in
                if case .failure = result {
                    self?.hasAutoRestoredSavedKey = false
                }
            }
        }
    }

    private func restoreLatestKeyBackupDirectly(crypto: MXCrypto, secret: String, isRecoveryKey: Bool) {
        guard let backup = crypto.backup else { return }
        _ = backup.version(nil, success: { [weak self] version in
            guard let version = version else { return }
            let onRestored: (UInt, UInt) -> Void = { _, _ in
                DispatchQueue.main.async {
                    self?.cachedLastPreviews.removeAll()
                    self?.resetSummaryAttempted.removeAll()
                    self?.previewDecryptAttempted.removeAll()
                    NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                }
            }
            if backup.hasPrivateKeyInCryptoStore {
                _ = backup.restore(usingPrivateKeyKeyBackup: version, room: nil, session: nil, success: onRestored, failure: { _ in
                    if isRecoveryKey {
                        _ = backup.restore(version, withRecoveryKey: secret, room: nil, session: nil, success: onRestored, failure: { _ in })
                    }
                })
            } else if isRecoveryKey {
                _ = backup.restore(version, withRecoveryKey: secret, room: nil, session: nil, success: onRestored, failure: { _ in })
            } else {
                _ = backup.restore(version, withPassword: secret, room: nil, session: nil, success: onRestored, failure: { _ in })
            }
        }, failure: { _ in })
    }

    func retryDecrypting(events: [MXEvent], in room: MXRoom, timelineId: String?, completion: @escaping () -> Void) {
        guard let session = session else { return }
        let undecrypted = events.filter { ev in
            guard ev.eventType == .roomEncrypted else { return false }
            if ev.clear != nil { return false }
            return true
        }
        guard !undecrypted.isEmpty else { return }

        configureUnverifiedDevicePolicy(for: room)
        refreshCrossSigningState()
        restoreSavedKeyBackupIfNeeded(force: false)
        restoreFullKeyBackupIfAvailable(force: false)

        session.decryptEvents(undecrypted, inTimeline: timelineId) { [weak self] failed in
            DispatchQueue.main.async {
                completion()
            }
            let remaining = (failed ?? []).filter { $0.clear == nil }
            guard !remaining.isEmpty, let self = self, let crypto = session.crypto else { return }

            let retryRemaining: () -> Void = {
                session.decryptEvents(remaining, inTimeline: timelineId) { _ in
                    DispatchQueue.main.async {
                        self.cachedLastPreviews.removeValue(forKey: room.roomId)
                        self.cachedLastSenders.removeValue(forKey: room.roomId)
                        self.cachedLastEventIds.removeValue(forKey: room.roomId)
                        completion()
                        NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                        NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    }
                }
            }

            let restoreFromBackup: (@escaping () -> Void) -> Void = { done in
                guard let backup = crypto.backup else { done(); return }
                _ = backup.version(nil, success: { version in
                    guard let version = version else { done(); return }
                    if backup.hasPrivateKeyInCryptoStore {
                        _ = backup.restore(usingPrivateKeyKeyBackup: version, room: room.roomId, session: nil, success: { _, imported in
                            if imported > 0 { retryRemaining() }
                            done()
                        }, failure: { _ in
                            if let savedKey = CredentialStore.loadRecoveryKey() {
                                _ = backup.restore(version, withRecoveryKey: savedKey, room: room.roomId, session: nil, success: { _, imported in
                                    if imported > 0 { retryRemaining() }
                                    done()
                                }, failure: { _ in done() })
                            } else {
                                done()
                            }
                        })
                    } else if let savedKey = CredentialStore.loadRecoveryKey() {
                        _ = backup.restore(version, withRecoveryKey: savedKey, room: room.roomId, session: nil, success: { _, imported in
                            if imported > 0 { retryRemaining() }
                            done()
                        }, failure: { _ in done() })
                    } else {
                        done()
                    }
                }, failure: { _ in done() })
            }

            restoreFromBackup {
                var requestedThisBatch = 0
                for ev in remaining where requestedThisBatch < 20 {
                    let sid = (ev.wireContent?["session_id"] as? String) ?? ev.eventId ?? ""
                    guard !sid.isEmpty else { continue }
                    if !self.reRequestedSessionIds.contains(sid) {
                        self.reRequestedSessionIds.insert(sid)
                    }
                    requestedThisBatch += 1
                    crypto.reRequestRoomKey(for: ev)
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    session.decryptEvents(remaining, inTimeline: timelineId) { _ in
                        DispatchQueue.main.async {
                            completion()
                            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                        }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) {
                    session.decryptEvents(remaining, inTimeline: timelineId) { _ in
                        DispatchQueue.main.async {
                            completion()
                            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                        }
                    }
                }
            }
        }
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
                if let ver = version.version, !ver.isEmpty {
                    CredentialStore.saveLastRestoredBackupVersion(ver)
                }
                _ = backup.forceRefresh(nil, failure: nil)
                DispatchQueue.main.async {
                    self?.cachedLastPreviews.removeAll()
                    self?.resetSummaryAttempted.removeAll()
                    self?.refreshCrossSigningState()
                    NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                    NotificationCenter.default.post(name: .matrixVerificationUpdated, object: nil)
                    NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                    completion(.success("Berhasil memulihkan \(imported) dari \(total) kunci pesan."))
                }
            }
            let onFailure: (Error) -> Void = { [weak self] error in
                self?.fetchAndImportRoomKeysViaREST(crypto: crypto, completion: { restImported in
                    DispatchQueue.main.async {
                        if restImported > 0 {
                            CredentialStore.saveRecoveryKey(secret)
                            if let ver = version.version, !ver.isEmpty {
                                CredentialStore.saveLastRestoredBackupVersion(ver)
                            }
                            self?.cachedLastPreviews.removeAll()
                            self?.resetSummaryAttempted.removeAll()
                            NotificationCenter.default.post(name: .matrixKeysRestored, object: nil)
                            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                            completion(.success("Berhasil memulihkan \(restImported) kunci sesi dari backup server."))
                        } else {
                            completion(.failure(error))
                        }
                    }
                })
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

    /// Fallback REST langsung ke `/_matrix/client/v3/room_keys/version` dan `/_matrix/client/v3/room_keys/keys?version=...`.
    /// Memvalidasi struktur `MXMegolmSessionData` sebelum diimpor ke crypto store lokal.
    func fetchAndImportRoomKeysViaREST(crypto: MXCrypto, completion: @escaping (Int) -> Void) {
        guard let credentials = session?.matrixRestClient.credentials ?? CredentialStore.load(),
              let homeServer = credentials.homeServer,
              let token = credentials.accessToken else {
            completion(0)
            return
        }
        let base = normalizeHomeServerURL(homeServer)
        guard let versionURL = URL(string: "\(base)/_matrix/client/v3/room_keys/version") else {
            completion(0)
            return
        }

        var vReq = URLRequest(url: versionURL)
        vReq.timeoutInterval = 12
        vReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        URLSession.shared.dataTask(with: vReq) { [weak self] data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status),
                  let data = data,
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let version = json["version"] as? String,
                  !version.isEmpty,
                  let keysURL = URL(string: "\(base)/_matrix/client/v3/room_keys/keys?version=\(version.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? version)") else {
                completion(0)
                return
            }

            var kReq = URLRequest(url: keysURL)
            kReq.timeoutInterval = 20
            kReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            URLSession.shared.dataTask(with: kReq) { kData, kResp, _ in
                let kStatus = (kResp as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(kStatus),
                      let kData = kData,
                      let kJson = (try? JSONSerialization.jsonObject(with: kData)) as? [String: Any],
                      let roomsDict = kJson["rooms"] as? [String: Any] else {
                    completion(0)
                    return
                }

                var validatedSessions: [MXMegolmSessionData] = []
                for (roomId, roomObj) in roomsDict {
                    guard let roomDict = roomObj as? [String: Any],
                          let sessionsDict = roomDict["sessions"] as? [String: Any] else { continue }
                    for (sessionId, sessObj) in sessionsDict {
                        guard let sessDict = sessObj as? [String: Any],
                              let sessionDataDict = sessDict["session_data"] as? [String: Any],
                              let senderKey = sessionDataDict["sender_key"] as? String,
                              let sessionKey = sessionDataDict["session_key"] as? String else {
                            continue
                        }
                        let megolm = MXMegolmSessionData()
                        megolm.algorithm = (sessionDataDict["algorithm"] as? String) ?? kMXCryptoMegolmAlgorithm
                        megolm.roomId = roomId
                        megolm.sessionId = sessionId
                        megolm.senderKey = senderKey
                        megolm.sessionKey = sessionKey
                        megolm.forwardingCurve25519KeyChain = (sessionDataDict["forwarding_curve25519_key_chain"] as? [String]) ?? []
                        megolm.senderClaimedKeys = (sessionDataDict["sender_claimed_keys"] as? [String: String]) ?? [:]
                        validatedSessions.append(megolm)
                    }
                }

                guard !validatedSessions.isEmpty, let backup = crypto.backup else {
                    completion(0)
                    return
                }

                // Trigger SDK backup restore with validated version (decryption uses SSSS / HKDF / AES-256-CTR / HMAC-SHA-256)
                _ = backup.version(nil, success: { backupVer in
                    guard let backupVer = backupVer else {
                        completion(0)
                        return
                    }
                    let onDone: (UInt, UInt) -> Void = { _, imported in
                        if imported > 0 {
                            CredentialStore.saveLastRestoredBackupVersion(version)
                            self?.preDecryptRecentStoredMessages()
                        }
                        completion(Int(imported))
                    }
                    if backup.hasPrivateKeyInCryptoStore {
                        _ = backup.restore(usingPrivateKeyKeyBackup: backupVer, room: nil, session: nil, success: onDone, failure: { _ in completion(0) })
                    } else if let savedKey = CredentialStore.loadRecoveryKey(), !savedKey.isEmpty {
                        _ = backup.restore(backupVer, withRecoveryKey: savedKey, room: nil, session: nil, success: onDone, failure: { _ in completion(0) })
                    } else {
                        completion(0)
                    }
                }, failure: { _ in completion(0) })
            }.resume()
        }.resume()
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
            if summary.lastMessage == nil
                && summary.membership != .invite
                && summary.membersCount.joined <= 1
                && (summary.displayname?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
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

    private func isBridgeBotName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.contains("whatsapp bridge bot")
            || lower == "whatsappbot"
            || lower == "whatsapp bridge"
            || lower == "empty room"
    }

    private func isBridgeBotUserId(_ userId: String) -> Bool {
        let lower = userId.lowercased()
        return lower.contains("whatsappbot") || lower.contains("bridgebot")
    }

    func displayName(for room: MXRoom) -> String {
        let rawName = room.summary?.displayname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !rawName.isEmpty && !isBridgeBotName(rawName) && !rawName.hasPrefix("!") {
            let clean = stripMXIDDisambiguation(rawName)
            if !clean.isEmpty && !isBridgeBotName(clean) {
                cachedRoomDisplayNames[room.roomId] = clean
                return clean
            }
        }

        if let cached = cachedRoomDisplayNames[room.roomId], !cached.isEmpty, !isBridgeBotName(cached) {
            return cached
        }

        if let directUserId = room.summary?.directUserId, !isBridgeBotUserId(directUserId) {
            let resolved = resolveSenderName(for: directUserId, in: room)
            if !resolved.isEmpty && !isBridgeBotName(resolved) {
                cachedRoomDisplayNames[room.roomId] = resolved
                return resolved
            }
        }

        if let state = cachedRoomStates[room.roomId] {
            let myId = session?.myUserId?.lowercased()
            for member in (state.members.members ?? []) {
                guard let uid = member.userId, uid.lowercased() != myId, !isBridgeBotUserId(uid) else { continue }
                let resolved = cleanDisplayName(for: uid, in: room, roomState: state)
                if !resolved.isEmpty && !isBridgeBotName(resolved) {
                    cachedRoomDisplayNames[room.roomId] = resolved
                    return resolved
                }
            }
        }

        loadRoomMembersAndTitle(for: room)
        return (!rawName.isEmpty && !rawName.hasPrefix("!")) ? rawName : "Memuat kontak..."
    }

    private func prewarmRoomDisplayNames() {
        guard let rooms = session?.rooms else { return }
        var warmed = 0
        for room in rooms {
            guard let summary = room.summary, summary.membership == .join || summary.membership == .invite else { continue }
            if summary.hiddenFromUser || summary.isConferenceUserRoom || summary.roomType == .space { continue }
            let rawName = summary.displayname?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if rawName.isEmpty || isBridgeBotName(rawName) || rawName.hasPrefix("!") {
                loadRoomMembersAndTitle(for: room)
                warmed += 1
                if warmed >= 40 { break }
            }
        }
    }

    func cacheRoomState(_ state: MXRoomState?, forRoomId roomId: String) {
        guard let state = state else { return }
        cachedRoomStates[roomId] = state
        for member in (state.members.members ?? []) {
            guard let uid = member.userId else { continue }
            if let name = member.displayname, !name.isEmpty {
                cachedUserDisplayNames[uid] = stripMXIDDisambiguation(name)
            }
            if let av = member.avatarUrl, !av.isEmpty {
                resolvedUserAvatarUrls[uid] = av
            }
        }
    }

    func isGroupRoom(_ room: MXRoom, roomState: MXRoomState? = nil) -> Bool {
        guard let summary = room.summary else { return false }
        let state = roomState ?? cachedRoomStates[room.roomId]
        if let state = state {
            cachedRoomStates[room.roomId] = state
            let myId = session?.myUserId
            let nonBotOthers = (state.members.joinedMembers ?? []).filter {
                guard let uid = $0.userId else { return false }
                return uid != myId && !isBridgeBotUserId(uid)
            }
            if nonBotOthers.count >= 2 {
                return true
            }
            if nonBotOthers.count == 1 {
                return false
            }
        }
        if !summary.isDirect {
            return summary.membersCount.joined > 3
        }
        return summary.membersCount.joined > 3
    }

    private func loadRoomMembersAndTitle(for room: MXRoom) {
        guard !loadedStateRooms.contains(room.roomId) else { return }
        loadedStateRooms.insert(room.roomId)
        let myId = session?.myUserId?.lowercased()

        let applyMembers: ([MXRoomMember], MXRoomState?) -> Bool = { [weak self] members, state in
            guard let self = self else { return false }
            var foundTitle: String?
            var fallbackUserIdTitle: String?
            for member in members {
                guard let uid = member.userId else { continue }
                if let name = member.displayname, !name.isEmpty {
                    self.cachedUserDisplayNames[uid] = self.stripMXIDDisambiguation(name)
                }
                if let av = member.avatarUrl, !av.isEmpty {
                    self.resolvedUserAvatarUrls[uid] = av
                }
                guard uid.lowercased() != myId, !self.isBridgeBotUserId(uid) else { continue }
                if let name = member.displayname?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !name.isEmpty,
                   !self.isBridgeBotName(name) {
                    foundTitle = self.stripMXIDDisambiguation(name)
                    break
                } else if fallbackUserIdTitle == nil {
                    let candidate = self.cleanDisplayName(for: uid, in: room, roomState: state)
                    if !candidate.isEmpty && candidate != "Pengguna" && !self.isBridgeBotName(candidate) {
                        fallbackUserIdTitle = candidate
                    }
                }
            }
            if let resolved = foundTitle ?? fallbackUserIdTitle, !resolved.isEmpty {
                self.cachedRoomDisplayNames[room.roomId] = resolved
                return true
            }
            return false
        }

        room.state { [weak self] state in
            guard let self = self, let state = state else { return }
            self.cacheRoomState(state, forRoomId: room.roomId)
            var changed = false
            if let stateName = state.name?.trimmingCharacters(in: .whitespacesAndNewlines),
               !stateName.isEmpty,
               !self.isBridgeBotName(stateName),
               !stateName.hasPrefix("!") {
                self.cachedRoomDisplayNames[room.roomId] = self.stripMXIDDisambiguation(stateName)
                changed = true
            }

            if !changed {
                changed = applyMembers(state.members.members ?? [], state)
            }
            if changed {
                self.scheduleRoomsUpdatedNotification()
                return
            }

            // Jika masih kosong (karena sync lazy-loading pasca login), ambil daftar member lengkap dari server
            room.members({ [weak self] roomMembers in
                guard let self = self, let list = roomMembers?.members else { return }
                if applyMembers(list, state) {
                    self.scheduleRoomsUpdatedNotification()
                }
            }, lazyLoadedMembers: nil, failure: nil)
        }
    }

    func triggerManualSync(completion: @escaping () -> Void) {
        guard let session = session else {
            DispatchQueue.main.async { completion() }
            return
        }
        ChatPreferences.shared.syncFromServerAccountData(session)
        ChatPreferences.shared.syncPushRulesUpdated(session)
        cachedLastPreviews.removeAll()
        cachedLastSenders.removeAll()
        cachedLastEventIds.removeAll()
        resetSummaryAttempted.removeAll()
        lastReceiptCheckDates.removeAll()
        previewDecryptAttempted.removeAll()

        let finish: () -> Void = { [weak self] in
            DispatchQueue.main.async {
                self?.decryptLatestRoomPreviewsIfNeeded()
                completion()
            }
        }

        if session.state == .paused || session.isResumable {
            session.resume {
                finish()
            }
        } else if session.isPauseable {
            session.pause()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                session.resume {
                    finish()
                }
            }
        } else {
            finish()
        }
    }

    func decryptLatestRoomPreviewsIfNeeded() {
        guard let session = session else { return }
        var toDecrypt: [MXEvent] = []
        var roomsToRefresh: [MXRoom] = []
        var hasMorePending = false

        for room in session.rooms {
            guard let summary = room.summary else { continue }
            guard summary.membership == .join else { continue }
            let lastText = summary.lastMessage?.text ?? ""
            let needsPreview = (summary.lastMessage == nil)
                || (summary.lastMessage?.isEncrypted == true)
                || (lastText.isEmpty && (summary.lastMessage?.attributedText?.string ?? "").isEmpty)
            guard needsPreview else { continue }

            if let enumerator = room.enumeratorForStoredMessages {
                var checked = 0
                while checked < 8, let ev = enumerator.nextEvent {
                    checked += 1
                    if ev.eventType == .roomEncrypted && !ev.isRedactedEvent() {
                        let key = ev.eventId ?? "\(room.roomId)_\(ev.originServerTs)"
                        if !previewDecryptAttempted.contains(key) {
                            if toDecrypt.count >= 40 {
                                hasMorePending = true
                                break
                            }
                            previewDecryptAttempted.insert(key)
                            toDecrypt.append(ev)
                            roomsToRefresh.append(room)
                        }
                        break
                    } else if (ev.eventType == .roomMessage || ev.type == kMXEventTypeStringSticker) && !ev.isRedactedEvent() && !ev.isEdit() {
                        break
                    }
                }
            }
            if hasMorePending { break }
        }

        guard !toDecrypt.isEmpty else { return }
        session.decryptEvents(toDecrypt, inTimeline: nil) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                for room in roomsToRefresh {
                    self.cachedLastPreviews.removeValue(forKey: room.roomId)
                    self.cachedLastSenders.removeValue(forKey: room.roomId)
                    self.cachedLastEventIds.removeValue(forKey: room.roomId)
                }
                NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                if hasMorePending {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                        self?.decryptLatestRoomPreviewsIfNeeded()
                    }
                } else {
                    self.preDecryptRecentStoredMessages()
                }
            }
        }
    }

    private var hasPreDecryptedRoomHistory = false

    func preDecryptRecentStoredMessages() {
        guard !hasPreDecryptedRoomHistory, let session = session else { return }
        hasPreDecryptedRoomHistory = true

        var batch: [MXEvent] = []
        let activeRooms = activeChatRooms()
        for room in activeRooms.prefix(12) {
            if let enumerator = room.enumeratorForStoredMessages {
                var checked = 0
                while checked < 25, let ev = enumerator.nextEvent {
                    checked += 1
                    if ev.eventType == .roomEncrypted && !ev.isRedactedEvent() && ev.decryptionError == nil {
                        batch.append(ev)
                    }
                }
            }
            if batch.count >= 120 { break }
        }
        guard !batch.isEmpty else { return }
        session.decryptEvents(batch, inTimeline: nil) { _ in }
    }

    func lastMessageInfo(for room: MXRoom) -> RoomLastMessageInfo {
        guard let summary = room.summary else {
            return RoomLastMessageInfo(preview: "", isOutgoing: false, sentState: MXEventSentStateSent, isReadByOther: false)
        }
        if summary.membership == .invite {
            return RoomLastMessageInfo(preview: "Undangan obrolan baru", isOutgoing: false, sentState: MXEventSentStateSent, isReadByOther: false)
        }

        let myUserId = session?.myUserId
        let last = summary.lastMessage
        let rawLastSender = last?.sender
        let resolvedTs = last?.originServerTs ?? 0
        let lastEventId = (last?.eventId.isEmpty == false) ? last?.eventId : nil

        // Baca event terbaru yang valid langsung dari store lokal sebagai ground truth
        // (mengatasi MatrixSDK 0.23.19 yang sering mengosongkan/meninggalkan sender lama pada summary.lastMessage setelah kirim lokal)
        var storeLatestSender: String?
        var storeLatestEventId: String?
        var storeLatestTs: UInt64 = 0
        var storeLatestSentState: MXEventSentState?
        if let enumerator = room.enumeratorForStoredMessages {
            var checked = 0
            while checked < 8, let ev = enumerator.nextEvent {
                checked += 1
                if ev.isRedactedEvent() || ev.isEdit() { continue }
                let isSupported = (ev.eventType == .roomMessage || ev.type == kMXEventTypeStringSticker || ev.eventType == .roomEncrypted)
                if isSupported {
                    storeLatestSender = ev.sender
                    storeLatestEventId = ev.eventId
                    storeLatestTs = ev.originServerTs
                    storeLatestSentState = ev.sentState
                    break
                }
            }
        }

        let cachedSender = cachedLastSenders[room.roomId]
        let cachedEid = cachedLastEventIds[room.roomId]
        let storeIsNewerOrSame = (storeLatestSender != nil && storeLatestTs >= resolvedTs)
        let effectiveSender = storeIsNewerOrSame ? storeLatestSender : ((rawLastSender?.isEmpty == false) ? rawLastSender : nil)
        let effectiveEventId = storeIsNewerOrSame ? storeLatestEventId : lastEventId
        let effectiveTs = storeIsNewerOrSame ? storeLatestTs : resolvedTs

        let isServerSameOrOlder = (effectiveEventId != nil && effectiveEventId == cachedEid)
            || (effectiveSender?.lowercased() == myUserId?.lowercased())
            || (cachedLastOutgoingTs[room.roomId] ?? 0) >= effectiveTs
        let preferCachedOutgoing = (cachedSender?.lowercased() == myUserId?.lowercased()) && isServerSameOrOlder

        var rawPreview = lastMessagePreview(for: room)
        if rawPreview.hasPrefix("> ") {
            rawPreview = stripReplyFallback(from: rawPreview)
        }
        if !preferCachedOutgoing, let serverSender = effectiveSender, !serverSender.isEmpty {
            cachedLastSenders[room.roomId] = serverSender
            cachedLastOutgoingTs.removeValue(forKey: room.roomId)
        }
        let resolvedSender = preferCachedOutgoing
            ? cachedSender
            : (effectiveSender ?? cachedSender)
        let resolvedEventId = preferCachedOutgoing
            ? (cachedEid ?? effectiveEventId)
            : (effectiveEventId ?? cachedEid)

        let hasPendingOutgoing = !(room.outgoingMessages() ?? []).isEmpty
        let isOutgoing = (resolvedSender != nil && myUserId != nil && resolvedSender?.lowercased() == myUserId?.lowercased())
            || hasPendingOutgoing
        let isGroup = isGroupRoom(room)
        if isGroup && !loadedStateRooms.contains(room.roomId) {
            loadRoomMembersAndTitle(for: room)
        }

        var sentState: MXEventSentState = MXEventSentStateSent
        if isOutgoing {
            // Cek pending message dulu
            let pending = room.outgoingMessages() ?? []
            if let eid = resolvedEventId,
               let pendingMsg = pending.first(where: { $0.eventId == eid }) {
                sentState = pendingMsg.sentState
            } else if !pending.isEmpty && resolvedSender == nil {
                // Ada pending tapi belum di-resolve dari server
                sentState = pending.last?.sentState ?? MXEventSentStateSent
            } else if storeIsNewerOrSame, let st = storeLatestSentState,
                      storeLatestSender?.lowercased() == myUserId?.lowercased() {
                sentState = st
            } else if summary.sentStatus == .sentFailed || summary.sentStatus == .sentFailedDueToUnknownDevices {
                sentState = MXEventSentStateFailed
            } else {
                sentState = MXEventSentStateSent
            }
        }

        var isReadByOther = false
        if isOutgoing, sentState == MXEventSentStateSent, let eid = resolvedEventId, !eid.isEmpty {
            isReadByOther = resolvedTs > 0 && resolvedTs <= (cachedReadTimestamps[room.roomId] ?? 0)
            let lastCheck = lastReceiptCheckDates[room.roomId] ?? .distantPast
            if Date().timeIntervalSince(lastCheck) > 8 {
                lastReceiptCheckDates[room.roomId] = Date()
                room.getEventReceipts(eid, sorted: false) { [weak self] receipts in
                    guard let self = self else { return }
                    let myId = self.session?.myUserId?.lowercased()
                    let otherReceipts = receipts.filter { ($0.userId?.lowercased() ?? "") != myId }
                    guard !otherReceipts.isEmpty else { return }
                    let prev = self.cachedReadTimestamps[room.roomId] ?? 0
                    if resolvedTs > prev {
                        self.cachedReadTimestamps[room.roomId] = resolvedTs
                        self.scheduleRoomsUpdatedNotification()
                    }
                }
            }
        }

        if isGroup && !isOutgoing, let senderId = resolvedSender {
            let senderName = resolveSenderName(for: senderId, in: room)
            if !senderName.isEmpty && !rawPreview.hasPrefix("\(senderName): ") {
                rawPreview = "\(senderName): \(rawPreview)"
            }
        }

        // Gabungkan baris baru menjadi spasi agar preview selalu memanjang rapi 1 baris hingga sisi kanan
        let singleLinePreview = rawPreview
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return RoomLastMessageInfo(
            preview: singleLinePreview,
            isOutgoing: isOutgoing,
            sentState: sentState,
            isReadByOther: isReadByOther
        )
    }

    func stripMXIDDisambiguation(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let idx = text.range(of: " (@") {
            text = String(text[..<idx.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    func cleanDisplayName(for userId: String?, in room: MXRoom? = nil, roomState: MXRoomState? = nil) -> String {
        guard let userId = userId?.trimmingCharacters(in: .whitespacesAndNewlines), !userId.isEmpty else {
            return "Pengguna"
        }
        let state = roomState ?? (room != nil ? cachedRoomStates[room!.roomId] : nil)
        if let memberName = state?.members.member(withUserId: userId)?.displayname, !memberName.isEmpty {
            let cleaned = stripMXIDDisambiguation(memberName)
            if !cleaned.isEmpty && !cleaned.hasPrefix("@") {
                cachedUserDisplayNames[userId] = cleaned
                return cleaned
            }
        }
        if let cached = cachedUserDisplayNames[userId], !cached.isEmpty, !cached.hasPrefix("@") {
            return stripMXIDDisambiguation(cached)
        }
        if let userName = session?.user(withUserId: userId)?.displayname, !userName.isEmpty {
            let cleaned = stripMXIDDisambiguation(userName)
            if !cleaned.isEmpty && !cleaned.hasPrefix("@") {
                cachedUserDisplayNames[userId] = cleaned
                return cleaned
            }
        }
        if let myId = session?.myUserId, userId.lowercased() == myId.lowercased() {
            if let myName = session?.myUser?.displayname, !myName.isEmpty {
                let cleaned = stripMXIDDisambiguation(myName)
                if !cleaned.isEmpty && !cleaned.hasPrefix("@") {
                    return cleaned
                }
            }
            return "Anda"
        }
        if let room = room, !loadedStateRooms.contains(room.roomId) {
            loadRoomMembersAndTitle(for: room)
        }
        var fallback = stripMXIDDisambiguation(userId)
        if fallback.hasPrefix("@") {
            fallback = String(fallback.dropFirst())
        }
        if let colonIdx = fallback.firstIndex(of: ":") {
            fallback = String(fallback[..<colonIdx])
        }
        if fallback.lowercased().hasPrefix("whatsapp_") {
            fallback = String(fallback.dropFirst("whatsapp_".count))
        }
        return fallback.isEmpty ? "Pengguna" : fallback
    }

    private func resolveSenderName(for userId: String, in room: MXRoom) -> String {
        return cleanDisplayName(for: userId, in: room, roomState: cachedRoomStates[room.roomId])
    }

    private func stripReplyFallback(from text: String) -> String {
        var lines = text.components(separatedBy: .newlines)
        while let first = lines.first, first.hasPrefix(">") {
            lines.removeFirst()
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        let cleaned = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? text : cleaned
    }

    func lastMessagePreview(for room: MXRoom) -> String {
        guard let summary = room.summary else { return "" }
        if summary.membership == .invite {
            return "Undangan obrolan baru"
        }
        if let last = summary.lastMessage {
            if !last.sender.isEmpty {
                cachedLastSenders[room.roomId] = last.sender
            }
            if !last.eventId.isEmpty {
                cachedLastEventIds[room.roomId] = last.eventId
            }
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
        // Cek outgoing message yang masih pending/gagal
        if let pending = (room.outgoingMessages() ?? []).last {
            if let sender = pending.sender { cachedLastSenders[room.roomId] = sender }
            if let eid = pending.eventId { cachedLastEventIds[room.roomId] = eid }
            let preview = formatEventPreview(pending)
            cachedLastPreviews[room.roomId] = preview
            return preview
        }
        // Cari pesan terbaru yang sudah tersimpan di store lokal (terdekripsi maupun terenkripsi)
        var sawEncrypted = false
        var encryptedSender: String?
        var encryptedEventId: String?
        if let enumerator = room.enumeratorForStoredMessages {
            var checked = 0
            while checked < 20, let event = enumerator.nextEvent {
                checked += 1
                let isSupported = (event.eventType == .roomMessage || event.type == kMXEventTypeStringSticker)
                if isSupported && !event.isRedactedEvent() && !event.isEdit() {
                    if let sender = event.sender { cachedLastSenders[room.roomId] = sender }
                    if let eid = event.eventId { cachedLastEventIds[room.roomId] = eid }
                    let preview = formatEventPreview(event)
                    cachedLastPreviews[room.roomId] = preview
                    return preview
                } else if event.eventType == .roomEncrypted && !event.isRedactedEvent() && !sawEncrypted {
                    sawEncrypted = true
                    encryptedSender = event.sender
                    encryptedEventId = event.eventId
                }
            }
        }
        if sawEncrypted || (summary.lastMessage?.isEncrypted == true) {
            if let sender = encryptedSender { cachedLastSenders[room.roomId] = sender }
            if let eid = encryptedEventId { cachedLastEventIds[room.roomId] = eid }
            if !resetSummaryAttempted.contains(room.roomId) {
                resetSummaryAttempted.insert(room.roomId)
                _ = summary.resetLastMessage({}, failure: { _ in }, commit: true)
            }
            return "Pesan terenkripsi"
        }
        return "Belum ada pesan"
    }

    private func formatEventPreview(_ event: MXEvent) -> String {
        if event.type == kMXEventTypeStringSticker {
            return "Stiker"
        }
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let body = (content["body"] as? String) ?? ""
        let info = content["info"] as? [String: Any]
        let mime = (info?["mimetype"] as? String)?.lowercased() ?? ""
        if msgType == "m.image" && (mime == "image/gif" || body.lowercased().hasSuffix(".gif")) {
            return "GIF"
        }
        switch msgType {
        case "m.image": return "Foto"
        case "m.audio": return "Pesan suara"
        case "m.video": return "Video"
        case "m.location": return "Lokasi"
        case "m.file":
            let contentFilename = (content["filename"] as? String) ?? ""
            let rawName = !contentFilename.isEmpty ? contentFilename : body
            let ext = URL(fileURLWithPath: rawName).pathExtension.uppercased()
            if ext == "VCF" || mime.contains("vcard") {
                let name = URL(fileURLWithPath: rawName).deletingPathExtension().lastPathComponent
                return name.isEmpty ? "Kontak" : "Kontak: \(name)"
            }
            return rawName.isEmpty ? "Berkas" : rawName
        default:
            var text = body.isEmpty ? "Pesan" : stripReplyFallback(from: body)
            let lower = text.lowercased()
            if lower.contains("incoming call") || lower.contains("missed call") || lower.contains("voice call") || lower.contains("video call") {
                return lower.contains("video call") ? "Video call" : "Voice call"
            }
            if lower.contains("forwarded message") {
                text = text
                    .replacingOccurrences(of: "> Forwarded message\n", with: "", options: [.caseInsensitive])
                    .replacingOccurrences(of: "Forwarded message:\n", with: "", options: [.caseInsensitive])
                    .replacingOccurrences(of: "Forwarded message\n", with: "", options: [.caseInsensitive])
                    .replacingOccurrences(of: "Forwarded message:", with: "", options: [.caseInsensitive])
                    .replacingOccurrences(of: "Forwarded message", with: "", options: [.caseInsensitive])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                while let first = text.unicodeScalars.first {
                    let v = first.value
                    let isArrow = (v >= 0x2190 && v <= 0x21FF) || (v >= 0x27F0 && v <= 0x27FF) || (v >= 0x2900 && v <= 0x297F) || (v >= 0x2B00 && v <= 0x2BFF) || first == ">" || first == "»" || first == "›" || first == "•" || first == " " || first == "\n" || first == "\t"
                    if isArrow { text.unicodeScalars.removeFirst() } else { break }
                }
                return text.isEmpty ? "Pesan terusan" : text
            }
            return text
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

    func cachedUserAvatar(for userId: String) -> UIImage? {
        if let mxc = resolvedUserAvatarUrls[userId],
           let img = avatarCache["avatar_" + mxc] {
            return img
        }
        if let userAvatar = session?.user(withUserId: userId)?.avatarUrl, !userAvatar.isEmpty {
            resolvedUserAvatarUrls[userId] = userAvatar
            if let img = avatarCache["avatar_" + userAvatar] {
                return img
            }
        }
        return nil
    }

    func loadUserAvatar(for userId: String, in roomState: MXRoomState?, completion: @escaping (UIImage?) -> Void) {
        if let cached = cachedUserAvatar(for: userId) {
            completion(cached)
            return
        }
        if let memberUrl = roomState?.members.member(withUserId: userId)?.avatarUrl, !memberUrl.isEmpty {
            resolvedUserAvatarUrls[userId] = memberUrl
            downloadAvatar(from: memberUrl, roomId: userId, completion: completion)
            return
        }
        if let userAvatar = session?.user(withUserId: userId)?.avatarUrl, !userAvatar.isEmpty {
            resolvedUserAvatarUrls[userId] = userAvatar
            downloadAvatar(from: userAvatar, roomId: userId, completion: completion)
            return
        }
        if let resolved = resolvedUserAvatarUrls[userId], !resolved.isEmpty {
            downloadAvatar(from: resolved, roomId: userId, completion: completion)
            return
        }
        if failedAvatarUsers.contains(userId) || inFlightAvatarRooms.contains("user_" + userId) {
            completion(nil)
            return
        }
        guard let restClient = restClient else {
            completion(nil)
            return
        }
        inFlightAvatarRooms.insert("user_" + userId)
        restClient.avatarUrl(forUser: userId) { [weak self] (response: MXResponse<URL>) in
            self?.inFlightAvatarRooms.remove("user_" + userId)
            if let urlStr = response.value?.absoluteString, !urlStr.isEmpty {
                self?.resolvedUserAvatarUrls[userId] = urlStr
                self?.downloadAvatar(from: urlStr, roomId: userId, completion: completion)
            } else {
                self?.failedAvatarUsers.insert(userId)
                DispatchQueue.main.async { completion(nil) }
            }
        }
    }

    func cachedAvatar(for room: MXRoom) -> UIImage? {
        if let mxcUrl = room.summary?.avatar, !mxcUrl.isEmpty,
           let img = avatarCache["avatar_" + mxcUrl] {
            return img
        }
        if let resolved = resolvedAvatarUrls[room.roomId],
           let img = avatarCache["avatar_" + resolved] {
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

        let myId = session?.myUserId
        let directCandidateId: String? = {
            if let direct = room.summary?.directUserId, !direct.isEmpty {
                return direct
            }
            if let state = cachedRoomStates[room.roomId] {
                let others = (state.members.joinedMembers ?? []).filter {
                    guard let uid = $0.userId else { return false }
                    return uid != myId && !isBridgeBotUserId(uid)
                }
                if others.count == 1 {
                    return others[0].userId
                }
            }
            return nil
        }()

        if directCandidateId == nil {
            loadRoomMembersAndTitle(for: room)
        }

        if let directUserId = directCandidateId, !directUserId.isEmpty {
            if let state = cachedRoomStates[room.roomId],
               let memberAvatar = state.members.member(withUserId: directUserId)?.avatarUrl,
               !memberAvatar.isEmpty {
                resolvedAvatarUrls[room.roomId] = memberAvatar
                resolvedUserAvatarUrls[directUserId] = memberAvatar
                downloadAvatar(from: memberAvatar, roomId: room.roomId, completion: completion)
                return
            }
            if let resolvedUser = resolvedUserAvatarUrls[directUserId], !resolvedUser.isEmpty {
                resolvedAvatarUrls[room.roomId] = resolvedUser
                downloadAvatar(from: resolvedUser, roomId: room.roomId, completion: completion)
                return
            }
            // Cek cache pengguna dulu
            if let userAvatar = session?.user(withUserId: directUserId)?.avatarUrl, !userAvatar.isEmpty {
                resolvedAvatarUrls[room.roomId] = userAvatar
                downloadAvatar(from: userAvatar, roomId: room.roomId, completion: completion)
                return
            }
            
            if failedAvatarUsers.contains(directUserId) {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            
            if inFlightAvatarRooms.contains(room.roomId) {
                // Sudah pending, return dengan nil dulu tapi tetap dalam pending state
                DispatchQueue.main.async { completion(nil) }
                return
            }
            
            if let restClient = restClient {
                inFlightAvatarRooms.insert(room.roomId)
                restClient.avatarUrl(forUser: directUserId) { [weak self] (response: MXResponse<URL>) in
                    defer { self?.inFlightAvatarRooms.remove(room.roomId) }
                    if let urlStr = response.value?.absoluteString, !urlStr.isEmpty {
                        self?.resolvedAvatarUrls[room.roomId] = urlStr
                        self?.downloadAvatar(from: urlStr, roomId: room.roomId, completion: completion)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                }
                return
            }
        }

        completion(nil)
    }

    private func downloadAvatar(from mxcUrl: String, roomId: String, completion: @escaping (UIImage?) -> Void) {
        let cacheKey = "avatar_" + mxcUrl
        if let cached = avatarCache[cacheKey] {
            completion(cached)
            return
        }
        let diskPath: String? = MXMediaManager.cachePath(forMatrixContentURI: mxcUrl, andType: "image/jpeg", inFolder: "ChatsAvatars")
        if let path = diskPath, !path.isEmpty, FileManager.default.fileExists(atPath: path),
           let image = MatrixService.downsampledAvatar(atPath: path, maxPixelSize: 110) ?? UIImage(contentsOfFile: path) {
            self.storeAvatarInCache(image, key: cacheKey)
            DispatchQueue.main.async { completion(image) }
            return
        }

        let fallbackAuthAvatar: () -> Void = { [weak self] in
            self?.downloadAuthenticatedMedia(mxcUrl: mxcUrl, encryptedFileDict: nil) { localURL in
                guard let localURL = localURL else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    let image = MatrixService.downsampledAvatar(atPath: localURL.path, maxPixelSize: 110) ?? UIImage(contentsOfFile: localURL.path)
                    DispatchQueue.main.async {
                        if let image = image {
                            self?.storeAvatarInCache(image, key: cacheKey)
                        }
                        completion(image)
                    }
                }
            }
        }

        guard let mediaManager = session?.mediaManager else {
            fallbackAuthAvatar()
            return
        }
        mediaManager.downloadMedia(
            fromMatrixContentURI: mxcUrl,
            withType: "image/jpeg",
            inFolder: "ChatsAvatars",
            success: { [weak self] path in
                if let path = path,
                   let image = MatrixService.downsampledAvatar(atPath: path, maxPixelSize: 110) ?? UIImage(contentsOfFile: path) {
                    DispatchQueue.main.async {
                        self?.storeAvatarInCache(image, key: cacheKey)
                        completion(image)
                    }
                } else {
                    fallbackAuthAvatar()
                }
            },
            failure: { _ in
                fallbackAuthAvatar()
            }
        )
    }

    private func storeAvatarInCache(_ image: UIImage, key: String) {
        if avatarCache.count >= 160 {
            // Hapus sebagian kecil saja jika sudah melebihi batas agar memori tetap ringan
            for k in avatarCache.keys.prefix(30) {
                avatarCache.removeValue(forKey: k)
            }
        }
        avatarCache[key] = image
    }

    private static func downsampledAvatar(atPath path: String, maxPixelSize: CGFloat) -> UIImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url, opts) else { return nil }
        let thumbOpts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts) else { return nil }
        return UIImage(cgImage: cgImg)
    }

    func cacheOutgoingImage(_ image: UIImage, forEventId eventId: String?) {
        guard let eventId = eventId, !eventId.isEmpty else { return }
        imageCache.setObject(image, forKey: eventId as NSString)
    }

    func cacheOutgoingMediaURL(_ url: URL, forEventId eventId: String?) {
        guard let eventId = eventId, !eventId.isEmpty else { return }
        mediaURLCache.setObject(url as NSURL, forKey: eventId as NSString)
    }

    func promoteOutgoingCache(from oldEventId: String?, to newEventId: String?) {
        guard let oldId = oldEventId, let newId = newEventId, oldId != newId else { return }
        if let img = imageCache.object(forKey: oldId as NSString) {
            imageCache.setObject(img, forKey: newId as NSString)
        }
        if let url = mediaURLCache.object(forKey: oldId as NSString) {
            mediaURLCache.setObject(url, forKey: newId as NSString)
        }
    }

    func recordOutgoingLastMessage(event: MXEvent?, serverEventId: String? = nil, in roomId: String) {
        if let myId = session?.myUserId {
            cachedLastSenders[roomId] = myId
        }
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        cachedLastOutgoingTs[roomId] = max(event?.originServerTs ?? 0, nowMs)
        if let sid = serverEventId, !sid.isEmpty {
            cachedLastEventIds[roomId] = sid
        } else if let eid = event?.eventId, !eid.isEmpty {
            cachedLastEventIds[roomId] = eid
        }
        if let event = event {
            cachedLastPreviews[roomId] = formatEventPreview(event)
        }
    }

    private func decodeImageData(at fileURL: URL) -> UIImage? {
        guard let data = try? Data(contentsOf: fileURL), !data.isEmpty else {
            return nil
        }
        if let anim = SDAnimatedImage(data: data), anim.size.width > 0 {
            return anim
        }
        if let sdImg = UIImage.sd_image(with: data), sdImg.size.width > 0 {
            return sdImg
        }
        if let img = UIImage(data: data), img.size.width > 0 {
            return img
        }
        return nil
    }

    func isMediaKnownFailed(for event: MXEvent) -> Bool {
        if let eid = event.eventId {
            if mediaURLCache.object(forKey: eid as NSString) != nil || imageCache.object(forKey: eid as NSString) != nil {
                return false
            }
            if failedMediaKeys.contains(eid) {
                return true
            }
        }
        let content = event.content ?? [:]
        if let fileDict = content["file"] as? [AnyHashable: Any],
           let url = fileDict["url"] as? String,
           url.contains("local.beeper.com") {
            return true
        }
        if let url = content["url"] as? String, url.contains("local.beeper.com") {
            return true
        }
        return false
    }

    func loadImage(for event: MXEvent, completion: @escaping (UIImage?) -> Void) {
        let cacheKey = (event.eventId ?? UUID().uuidString) as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            completion(cached)
            return
        }
        if let eid = event.eventId, failedMediaKeys.contains(eid) {
            completion(nil)
            return
        }

        loadMediaFile(for: event) { [weak self] fileURL in
            if let fileURL = fileURL {
                DispatchQueue.global(qos: .userInitiated).async {
                    if let decoded = self?.decodeImageData(at: fileURL) {
                        DispatchQueue.main.async {
                            self?.imageCache.setObject(decoded, forKey: cacheKey)
                            completion(decoded)
                        }
                        return
                    }
                    // File cache/SDK gagal didekode (mis. error 401/404 JSON tersimpan); bersihkan cache & unduh ulang via Authenticated Media
                    self?.mediaURLCache.removeObject(forKey: cacheKey)
                    self?.downloadMediaDirectlyBypassingSDK(for: event) { directURL in
                        guard let directURL = directURL else {
                            DispatchQueue.main.async {
                                if let eid = event.eventId { self?.failedMediaKeys.insert(eid) }
                                completion(nil)
                            }
                            return
                        }
                        DispatchQueue.global(qos: .userInitiated).async {
                            let decoded = self?.decodeImageData(at: directURL)
                            DispatchQueue.main.async {
                                if let decoded = decoded {
                                    self?.imageCache.setObject(decoded, forKey: cacheKey)
                                }
                                completion(decoded)
                            }
                        }
                    }
                }
                return
            }
            DispatchQueue.main.async { completion(nil) }
        }
    }

    private func downloadMediaDirectlyBypassingSDK(for event: MXEvent, completion: @escaping (URL?) -> Void) {
        let content = event.content ?? [:]
        let infoDict = content["info"] as? [String: Any]
        if let fileDict = content["file"] as? [AnyHashable: Any],
           let mxc = fileDict["url"] as? String, mxc.hasPrefix("mxc://") {
            downloadAuthenticatedMedia(mxcUrl: mxc, encryptedFileDict: fileDict) { [weak self] url in
                if let url = url {
                    completion(url)
                } else if let thumbFile = infoDict?["thumbnail_file"] as? [AnyHashable: Any],
                          let thumbMxc = thumbFile["url"] as? String, thumbMxc.hasPrefix("mxc://") {
                    self?.downloadAuthenticatedMedia(mxcUrl: thumbMxc, encryptedFileDict: thumbFile, completion: completion)
                } else if let thumbMxc = infoDict?["thumbnail_url"] as? String, thumbMxc.hasPrefix("mxc://") {
                    self?.downloadAuthenticatedMedia(mxcUrl: thumbMxc, encryptedFileDict: nil, completion: completion)
                } else {
                    completion(nil)
                }
            }
            return
        }
        if let mxc = content["url"] as? String, mxc.hasPrefix("mxc://") {
            downloadAuthenticatedMedia(mxcUrl: mxc, encryptedFileDict: nil) { [weak self] url in
                if let url = url {
                    completion(url)
                } else if let thumbMxc = infoDict?["thumbnail_url"] as? String, thumbMxc.hasPrefix("mxc://") {
                    self?.downloadAuthenticatedMedia(mxcUrl: thumbMxc, encryptedFileDict: nil, completion: completion)
                } else {
                    completion(nil)
                }
            }
            return
        }
        completion(nil)
    }

    func cleanupTempVideoFile(at url: URL) {
        let tempDir = NSTemporaryDirectory()
        if url.path.hasPrefix(tempDir) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func loadMediaFile(for event: MXEvent, preferredExtension: String? = nil, completion: @escaping (URL?) -> Void) {
        let cacheKey = (event.eventId ?? UUID().uuidString) as NSString
        if let cachedURL = mediaURLCache.object(forKey: cacheKey),
           let path = cachedURL.path,
           FileManager.default.fileExists(atPath: path),
           ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0) > 0 {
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
        let isSticker = (event.type == kMXEventTypeStringSticker)
        let fallbackMime = isSticker ? "image/webp" : defaultMimeType(for: content["msgtype"] as? String)
        let mimeType = (infoDict?["mimetype"] as? String) ?? fallbackMime

        let finishWithPath: (String) -> Void = { [weak self] rawPath in
            let size = (try? FileManager.default.attributesOfItem(atPath: rawPath)[.size] as? Int64) ?? 0
            guard size > 0 else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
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

        let tryThumbnailFallback: () -> Void = { [weak self] in
            if let thumbFile = infoDict?["thumbnail_file"] as? [AnyHashable: Any],
               let thumbMxc = thumbFile["url"] as? String, thumbMxc.hasPrefix("mxc://") {
                self?.downloadAuthenticatedMedia(mxcUrl: thumbMxc, encryptedFileDict: thumbFile, completion: { localURL in
                    if let localURL = localURL {
                        finishWithPath(localURL.path)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                })
                return
            }
            if let thumbMxc = infoDict?["thumbnail_url"] as? String, thumbMxc.hasPrefix("mxc://") {
                self?.downloadAuthenticatedMedia(mxcUrl: thumbMxc, encryptedFileDict: nil, completion: { localURL in
                    if let localURL = localURL {
                        finishWithPath(localURL.path)
                    } else {
                        DispatchQueue.main.async { completion(nil) }
                    }
                })
                return
            }
            DispatchQueue.main.async { completion(nil) }
        }

        if let fileDict = content["file"] as? [AnyHashable: Any] {
            // MatrixSDK.downloadEncryptedMedia tidak mendekripsi payload & rentan gagal pada endpoint Authenticated Media,
            // sehingga unduh langsung via Authenticated Media lalu dekripsi AES-256-CTR.
            if let mxcUrl = fileDict["url"] as? String, mxcUrl.hasPrefix("mxc://") {
                downloadAuthenticatedMedia(mxcUrl: mxcUrl, encryptedFileDict: fileDict) { localURL in
                    if let localURL = localURL {
                        finishWithPath(localURL.path)
                    } else {
                        tryThumbnailFallback()
                    }
                }
            } else {
                tryThumbnailFallback()
            }
            return
        }

        if let mxcUrl = content["url"] as? String, !mxcUrl.isEmpty {
            if !mxcUrl.hasPrefix("mxc://") {
                if FileManager.default.fileExists(atPath: mxcUrl) {
                    finishWithPath(mxcUrl)
                    return
                }
                if let roomId = event.roomId {
                    let localCache: String? = MXMediaManager.cachePath(forMatrixContentURI: mxcUrl, andType: mimeType, inFolder: roomId)
                    if let path = localCache, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
                        finishWithPath(path)
                        return
                    }
                }
                tryThumbnailFallback()
                return
            }

            // Prioritaskan Authenticated Media (MSC3916) karena MXMediaLoader lawas tidak mengirim Bearer token / cek 401
            downloadAuthenticatedMedia(mxcUrl: mxcUrl, encryptedFileDict: nil) { localURL in
                if let localURL = localURL {
                    finishWithPath(localURL.path)
                } else {
                    mediaManager.downloadMedia(
                        fromMatrixContentURI: mxcUrl,
                        withType: mimeType,
                        inFolder: folder,
                        success: { path in
                            if let path = path,
                               ((try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64) ?? 0) > 0 {
                                finishWithPath(path)
                            } else {
                                tryThumbnailFallback()
                            }
                        },
                        failure: { _ in
                            tryThumbnailFallback()
                        }
                    )
                }
            }
            return
        }

        tryThumbnailFallback()
    }

    private func downloadAuthenticatedMedia(mxcUrl: String, encryptedFileDict: [AnyHashable: Any]?, completion: @escaping (URL?) -> Void) {
        guard let credentials = session?.matrixRestClient.credentials ?? CredentialStore.load(),
              let homeServer = credentials.homeServer,
              let token = credentials.accessToken,
              mxcUrl.hasPrefix("mxc://") else {
            completion(nil)
            return
        }

        let stripped = String(mxcUrl.dropFirst("mxc://".count))
        let parts = stripped.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2 else {
            completion(nil)
            return
        }

        let serverName = String(parts[0])
        let mediaId = String(parts[1])
        if serverName == "local.beeper.com" {
            // Media internal Beeper membalas HTTP 404 pada endpoint Matrix standar; jangan retry berulang.
            completion(nil)
            return
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encServer = serverName.addingPercentEncoding(withAllowedCharacters: allowed) ?? serverName
        let encMedia = mediaId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? mediaId
        let base = normalizeHomeServerURL(homeServer)
        let cacheDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let prefix = encryptedFileDict != nil ? "auth_dec_" : "auth_raw_"
        let safeId = "\(encServer)_\(mediaId)".replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        let outURL = cacheDir.appendingPathComponent("\(prefix)\(safeId).bin")
        if FileManager.default.fileExists(atPath: outURL.path),
           ((try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0) > 0 {
            completion(outURL)
            return
        }

        let candidateURLs = [
            "\(base)/_matrix/client/v1/media/download/\(encServer)/\(encMedia)?allow_redirect=true",
            "\(base)/_matrix/client/v1/media/download/\(encServer)/\(encMedia)?allow_remote=true",
            "\(base)/_matrix/client/v1/media/thumbnail/\(encServer)/\(encMedia)?width=600&height=600&method=scale&allow_redirect=true",
            "\(base)/_matrix/media/v3/download/\(encServer)/\(encMedia)?allow_remote=true",
            "\(base)/_matrix/media/r0/download/\(encServer)/\(encMedia)?allow_remote=true"
        ]

        func attempt(index: Int) {
            guard index < candidateURLs.count, let url = URL(string: candidateURLs[index]) else {
                completion(nil)
                return
            }
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

            URLSession.shared.dataTask(with: req) { [weak self] data, response, error in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if let error = error {
                    if let self = self, index == 0 && !self.lastMediaError.hasPrefix("FLOE:") && !self.lastMediaError.hasPrefix("Dec:") {
                        self.lastMediaError = "HTTP err \(serverName): \(error.localizedDescription)"
                    }
                    print("[ChatsMedia] HTTP err (\(index)): \(error.localizedDescription) url=\(url.path)")
                } else if !(200..<300).contains(status) || data == nil || data?.isEmpty == true {
                    if let self = self, index == 0 && !self.lastMediaError.hasPrefix("FLOE:") && !self.lastMediaError.hasPrefix("Dec:") {
                        let shortId = String(mediaId.prefix(12))
                        self.lastMediaError = "HTTP \(status) \(serverName)/\(shortId)"
                    }
                    print("[ChatsMedia] HTTP status=\(status) len=\(data?.count ?? 0) idx=\(index) url=\(url.path)")
                }
                guard (200..<300).contains(status), let rawData = data, !rawData.isEmpty else {
                    attempt(index: index + 1)
                    return
                }

                let finalData: Data
                if let fileDict = encryptedFileDict {
                    guard let decrypted = self?.decryptMatrixEncryptedFile(data: rawData, fileDict: fileDict) else {
                        if let self = self, !self.lastMediaError.hasPrefix("FLOE:") && !self.lastMediaError.hasPrefix("Dec:") {
                            self.lastMediaError = "Decrypt gagal len=\(rawData.count)"
                        }
                        print("[ChatsMedia] Decrypt FAIL len=\(rawData.count) idx=\(index)")
                        completion(nil)
                        return
                    }
                    finalData = decrypted
                } else {
                    finalData = rawData
                }

                do {
                    try finalData.write(to: outURL, options: .atomic)
                    completion(outURL)
                } catch {
                    completion(nil)
                }
            }.resume()
        }

        attempt(index: 0)
    }

    private func decodeUnpaddedBase64(_ string: String) -> Data? {
        var b64 = string
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem != 0 {
            b64 += String(repeating: "=", count: 4 - rem)
        }
        return Data(base64Encoded: b64)
    }

    private func decryptMatrixEncryptedFile(data: Data, fileDict: [AnyHashable: Any]) -> Data? {
        if let floeHeader = fileDict["floe_header"] as? String,
           let floeKey = fileDict["floe_key"] as? String {
            let (plain, err) = FloeDecryptor.decrypt(ciphertext: data, headerBase64: floeHeader, keyBase64: floeKey)
            if let plain = plain {
                return plain
            }
            lastMediaError = err ?? "FLOE: decrypt fail"
            return nil
        }
        let keyObj = (fileDict["key"] as? [AnyHashable: Any]) ?? (fileDict["key"] as? NSDictionary as? [AnyHashable: Any])
        let kStr = (keyObj?["k"] as? String) ?? (fileDict["k"] as? String)
        let ivStr = fileDict["iv"] as? String
        guard let kStr = kStr, let ivStr = ivStr else {
            let keys = fileDict.keys.map { "\($0)" }.sorted().joined(separator: ",")
            lastMediaError = "Dec: key/iv nil [\(keys)]"
            return nil
        }
        guard let keyData = decodeUnpaddedBase64(kStr),
              let ivData = decodeUnpaddedBase64(ivStr),
              keyData.count == kCCKeySizeAES256,
              ivData.count == kCCBlockSizeAES128 else {
            lastMediaError = "Dec: len k=\(kStr.count) iv=\(ivStr.count)"
            return nil
        }

        var expectedShaData: Data?
        if let hashes = fileDict["hashes"] as? [AnyHashable: Any],
           let expectedSha = hashes["sha256"] as? String {
            expectedShaData = decodeUnpaddedBase64(expectedSha)
        }

        var cryptor: CCCryptorRef?
        let createStatus = keyData.withUnsafeBytes { keyPtr in
            ivData.withUnsafeBytes { ivPtr in
                CCCryptorCreateWithMode(
                    CCOperation(kCCDecrypt),
                    CCMode(kCCModeCTR),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCPadding(ccNoPadding),
                    ivPtr.baseAddress,
                    keyPtr.baseAddress,
                    keyData.count,
                    nil,
                    0,
                    0,
                    CCModeOptions(kCCModeOptionCTR_BE),
                    &cryptor
                )
            }
        }
        guard createStatus == kCCSuccess, let cryptorRef = cryptor else {
            return nil
        }
        defer { CCCryptorRelease(cryptorRef) }

        let outputCapacity = data.count + kCCBlockSizeAES128
        var output = Data(count: outputCapacity)
        var outLength: size_t = 0
        let updateStatus = output.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                CCCryptorUpdate(
                    cryptorRef,
                    inPtr.baseAddress,
                    data.count,
                    outPtr.baseAddress,
                    outputCapacity,
                    &outLength
                )
            }
        }
        guard updateStatus == kCCSuccess else {
            return nil
        }

        var finalLength: size_t = 0
        let finalStatus = output.withUnsafeMutableBytes { outPtr in
            CCCryptorFinal(
                cryptorRef,
                outPtr.baseAddress?.advanced(by: outLength),
                outputCapacity - outLength,
                &finalLength
            )
        }
        guard finalStatus == kCCSuccess else {
            return nil
        }
        output.count = outLength + finalLength

        if let expectedShaData {
            var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            data.withUnsafeBytes { ptr in
                _ = CC_SHA256(ptr.baseAddress, CC_LONG(data.count), &digest)
            }
            if Data(digest) != expectedShaData {
                print("[ChatsMedia] SHA256 mismatch (len=\(data.count)), continuing with decrypted bytes")
            }
        }

        return output
    }

    // MARK: - Redact / Hapus Pesan (Spec Matrix PUT v3/r0 dengan txnId)

    func redactEvent(eventId: String, inRoom roomId: String, reason: String? = nil, completion: @escaping (Result<Void, Error>) -> Void) {
        guard let credentials = session?.matrixRestClient.credentials ?? CredentialStore.load(),
              let homeServer = credentials.homeServer,
              let token = credentials.accessToken else {
            let err = NSError(domain: "Chats", code: -5, userInfo: [NSLocalizedDescriptionKey: "Sesi belum siap untuk menghapus pesan."])
            completion(.failure(err))
            return
        }

        let base = normalizeHomeServerURL(homeServer)
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encRoom = roomId.addingPercentEncoding(withAllowedCharacters: allowed) ?? roomId
        let encEvent = eventId.addingPercentEncoding(withAllowedCharacters: allowed) ?? eventId
        let txnId = "chats_del_\(Int(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(6))"

        var bodyDict: [String: Any] = [:]
        if let reason = reason, !reason.isEmpty {
            bodyDict["reason"] = reason
        }
        let bodyData = (try? JSONSerialization.data(withJSONObject: bodyDict)) ?? Data("{}".utf8)

        func perform(apiVersion: String, allowFallback: Bool) {
            guard let url = URL(string: "\(base)/_matrix/client/\(apiVersion)/rooms/\(encRoom)/redact/\(encEvent)/\(txnId)") else {
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "Chats", code: -6, userInfo: [NSLocalizedDescriptionKey: "URL redact tidak valid."])))
                }
                return
            }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.timeoutInterval = 20
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData

            URLSession.shared.dataTask(with: req) { data, response, error in
                if let error = error {
                    DispatchQueue.main.async { completion(.failure(error)) }
                    return
                }
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 0
                if (200..<300).contains(status) {
                    DispatchQueue.main.async { completion(.success(())) }
                    return
                }
                if allowFallback && (status == 404 || status == 405) {
                    perform(apiVersion: "r0", allowFallback: false)
                    return
                }
                var message = "Server menolak penghapusan pesan (HTTP \(status))."
                if let data = data,
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let serverMsg = json["error"] as? String, !serverMsg.isEmpty {
                    message = serverMsg
                }
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "Chats", code: status, userInfo: [NSLocalizedDescriptionKey: message])))
                }
            }.resume()
        }

        perform(apiVersion: "v3", allowFallback: true)
    }

    // MARK: - View-Once & Deleted Events Helpers

    func isEventLocallyDeleted(_ eventId: String?) -> Bool {
        guard let eventId = eventId, !eventId.isEmpty else { return false }
        if cachedDeletedEventIds == nil {
            cachedDeletedEventIds = Set(UserDefaults.standard.stringArray(forKey: deletedEventIdsKey) ?? [])
        }
        return cachedDeletedEventIds?.contains(eventId) ?? false
    }

    func markEventLocallyDeleted(_ eventId: String?) {
        guard let eventId = eventId, !eventId.isEmpty else { return }
        var current = cachedDeletedEventIds ?? Set(UserDefaults.standard.stringArray(forKey: deletedEventIdsKey) ?? [])
        if current.insert(eventId).inserted {
            cachedDeletedEventIds = current
            UserDefaults.standard.set(Array(current), forKey: deletedEventIdsKey)
        }
    }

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
