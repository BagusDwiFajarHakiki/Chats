import Foundation
import MatrixSDK

extension Notification.Name {
    static let chatPreferencesDidChange = Notification.Name("ChatsPreferencesDidChange")
}

/// Mengelola status Pin (m.favourite), Arsip (m.lowpriority), Senyap (Push Rules),
/// serta preferensi arsip yang tersinkron dua arah dengan backend Matrix (Beeper).
final class ChatPreferences {

    static let shared = ChatPreferences()

    private let accountDataType = "com.chats.preferences"
    private let archivedAtKey = "chats.archivedTimestamps"
    private let hiddenAtKey = "chats.hiddenTimestamps"
    private let keepArchivedKey = "chats.keepArchivedChats"

    private let defaults = UserDefaults.standard

    // Cache optimistik sementara menunggu konfirmasi /sync dari server
    private var pendingPinOverrides: [String: Bool] = [:]
    private var pendingArchiveOverrides: [String: Bool] = [:]
    private var pendingMuteOverrides: [String: Bool] = [:]

    private init() {}

    /// Jika true (default seperti WA): chat arsip tetap di folder Arsip meski ada pesan baru.
    /// Jika false: chat arsip bisa keluar ke daftar utama saat ada pesan baru (KECUALI jika disenyapkan!).
    var keepArchivedChats: Bool {
        get {
            if defaults.object(forKey: keepArchivedKey) == nil { return true }
            return defaults.bool(forKey: keepArchivedKey)
        }
        set {
            defaults.set(newValue, forKey: keepArchivedKey)
            pushAccountPreferencesToServer()
            NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
        }
    }

    // MARK: - Sinkronisasi Dua Arah dengan Backend Matrix

    func syncFromServerAccountData(_ session: MXSession?) {
        // Bersihkan override optimistik yang sudah tersinkron di room state
        if let rooms = session?.rooms {
            for room in rooms {
                if let expectedPin = pendingPinOverrides[room.roomId] {
                    let serverPin = room.accountData?.tags?[kMXRoomTagFavourite] != nil
                    if expectedPin == serverPin {
                        pendingPinOverrides.removeValue(forKey: room.roomId)
                    }
                }
                if let expectedArch = pendingArchiveOverrides[room.roomId] {
                    let serverArch = room.accountData?.tags?[kMXRoomTagLowPriority] != nil
                    if expectedArch == serverArch {
                        pendingArchiveOverrides.removeValue(forKey: room.roomId)
                    }
                }
            }
        }

        guard let dict = session?.accountData?.accountData(forEventType: accountDataType) else { return }

        if let keep = dict["keep_archived"] as? Bool {
            defaults.set(keep, forKey: keepArchivedKey)
        }
        if let archivedMap = dict["archived_at"] as? [String: NSNumber] {
            defaults.set(archivedMap, forKey: archivedAtKey)
        }
        if let hiddenMap = dict["hidden_at"] as? [String: NSNumber] {
            defaults.set(hiddenMap, forKey: hiddenAtKey)
        }
    }

    func syncPushRulesUpdated(_ session: MXSession?) {
        guard let session = session else { return }
        for room in session.rooms {
            if let expectedMute = pendingMuteOverrides[room.roomId] {
                let serverMute = isRoomMutedOnServer(roomId: room.roomId, session: session)
                if expectedMute == serverMute {
                    pendingMuteOverrides.removeValue(forKey: room.roomId)
                }
            }
        }
    }

    private func pushAccountPreferencesToServer() {
        guard let session = MatrixService.shared.session else { return }
        let payload: [String: Any] = [
            "keep_archived": keepArchivedChats,
            "archived_at": defaults.dictionary(forKey: archivedAtKey) ?? [:],
            "hidden_at": defaults.dictionary(forKey: hiddenAtKey) ?? [:]
        ]
        _ = session.setAccountData(payload, forType: accountDataType, success: {}, failure: { _ in })
    }

    // MARK: - Pin (m.favourite di Backend Matrix)

    func isPinned(_ room: MXRoom) -> Bool {
        if let override = pendingPinOverrides[room.roomId] {
            return override
        }
        return room.accountData?.tags?[kMXRoomTagFavourite] != nil
    }

    func togglePin(_ room: MXRoom) {
        let next = !isPinned(room)
        pendingPinOverrides[room.roomId] = next
        NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)

        if next {
            _ = room.addTag(kMXRoomTagFavourite, withOrder: "0.5") { [weak self] _ in
                self?.pendingPinOverrides.removeValue(forKey: room.roomId)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
                }
            }
        } else {
            _ = room.removeTag(kMXRoomTagFavourite) { [weak self] _ in
                self?.pendingPinOverrides.removeValue(forKey: room.roomId)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
                }
            }
        }
    }

    // MARK: - Mute / Senyap (Push Rules di Backend Matrix)

    func isMuted(_ room: MXRoom) -> Bool {
        if let override = pendingMuteOverrides[room.roomId] {
            return override
        }
        return isRoomMutedOnServer(roomId: room.roomId, session: MatrixService.shared.session)
    }

    private func isRoomMutedOnServer(roomId: String, session: MXSession?) -> Bool {
        guard let rule = session?.notificationCenter?.rule(byId: roomId), rule.enabled else {
            return false
        }
        let actions = (rule.actions as? [MXPushRuleAction]) ?? []
        return actions.contains { $0.actionType == MXPushRuleActionTypeDontNotify }
    }

    func toggleMute(_ room: MXRoom) {
        let next = !isMuted(room)
        pendingMuteOverrides[room.roomId] = next
        NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)

        guard let nc = MatrixService.shared.session?.notificationCenter else { return }
        if next {
            if let existing = nc.rule(byId: room.roomId) {
                nc.removeRule(existing)
            }
            nc.addRoomRule(room.roomId, notify: false, sound: false, highlight: false)
        } else {
            if let existing = nc.rule(byId: room.roomId) {
                nc.removeRule(existing)
            }
        }
    }

    // MARK: - Archive / Arsip (m.lowpriority di Backend Matrix)

    func isArchived(_ room: MXRoom, lastMessageTs: UInt64) -> Bool {
        let serverArchived = pendingArchiveOverrides[room.roomId] ?? (room.accountData?.tags?[kMXRoomTagLowPriority] != nil)
        guard serverArchived else { return false }

        // Aturan user: chat yang disenyapkan + diarsipkan TIDAK AKAN keluar ke halaman awal lagi
        // meskipun keepArchivedChats diset false (boleh keluar dari arsip).
        if isMuted(room) {
            return true
        }

        if keepArchivedChats {
            return true
        }

        let map = archivedMap()
        if let archivedAtMs = map[room.roomId], lastMessageTs > archivedAtMs {
            // Keluarkan otomatis dari arsip di frontend DAN backend
            setArchived(room, archived: false, syncServerPrefs: true)
            return false
        }
        return true
    }

    func setArchived(_ room: MXRoom, archived: Bool, syncServerPrefs: Bool = true) {
        pendingArchiveOverrides[room.roomId] = archived
        var map = archivedMap()
        let lastTs = room.summary?.lastMessage?.originServerTs ?? 0
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)

        if archived {
            map[room.roomId] = max(lastTs, nowMs)
            // Jika sebelumnya di-pin, lepas pin di backend juga
            if isPinned(room) {
                pendingPinOverrides[room.roomId] = false
                _ = room.removeTag(kMXRoomTagFavourite) { _ in }
            }
            _ = room.addTag(kMXRoomTagLowPriority, withOrder: "0.5") { [weak self] _ in
                self?.pendingArchiveOverrides.removeValue(forKey: room.roomId)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
                }
            }
        } else {
            map.removeValue(forKey: room.roomId)
            _ = room.removeTag(kMXRoomTagLowPriority) { [weak self] _ in
                self?.pendingArchiveOverrides.removeValue(forKey: room.roomId)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
                }
            }
        }

        saveArchivedMap(map)
        if syncServerPrefs {
            pushAccountPreferencesToServer()
        }
        NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
    }

    private func archivedMap() -> [String: UInt64] {
        guard let dict = defaults.dictionary(forKey: archivedAtKey) as? [String: NSNumber] else { return [:] }
        var out: [String: UInt64] = [:]
        for (k, v) in dict {
            out[k] = v.uint64Value
        }
        return out
    }

    private func saveArchivedMap(_ map: [String: UInt64]) {
        var nsDict: [String: NSNumber] = [:]
        for (k, v) in map {
            nsDict[k] = NSNumber(value: v)
        }
        defaults.set(nsDict, forKey: archivedAtKey)
    }

    // MARK: - Remove / Hide Chat (Tersinkron ke Account Data Backend)

    func isHidden(_ roomId: String, lastMessageTs: UInt64) -> Bool {
        let map = hiddenMap()
        guard let hiddenAtMs = map[roomId] else { return false }
        if lastMessageTs > hiddenAtMs {
            unhide(roomId)
            return false
        }
        return true
    }

    func hideRoom(_ room: MXRoom) {
        var map = hiddenMap()
        let lastTs = room.summary?.lastMessage?.originServerTs ?? 0
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        map[room.roomId] = max(lastTs, nowMs)
        saveHiddenMap(map)
        pushAccountPreferencesToServer()
        NotificationCenter.default.post(name: .chatPreferencesDidChange, object: nil)
    }

    private func unhide(_ roomId: String) {
        var map = hiddenMap()
        map.removeValue(forKey: roomId)
        saveHiddenMap(map)
        pushAccountPreferencesToServer()
    }

    private func hiddenMap() -> [String: UInt64] {
        guard let dict = defaults.dictionary(forKey: hiddenAtKey) as? [String: NSNumber] else { return [:] }
        var out: [String: UInt64] = [:]
        for (k, v) in dict {
            out[k] = v.uint64Value
        }
        return out
    }

    private func saveHiddenMap(_ map: [String: UInt64]) {
        var nsDict: [String: NSNumber] = [:]
        for (k, v) in map {
            nsDict[k] = NSNumber(value: v)
        }
        defaults.set(nsDict, forKey: hiddenAtKey)
    }

    func clearAll() {
        pendingPinOverrides.removeAll()
        pendingArchiveOverrides.removeAll()
        pendingMuteOverrides.removeAll()
        defaults.removeObject(forKey: archivedAtKey)
        defaults.removeObject(forKey: hiddenAtKey)
    }
}
