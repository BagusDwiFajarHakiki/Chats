import Foundation
import Security
import MatrixSDK

struct SavedCredentials: Codable {
    let homeServer: String
    let userId: String
    let accessToken: String
    let deviceId: String?
}

/// Menyimpan kredensial Matrix secara aman di iOS Keychain.
enum CredentialStore {
    private static let service = "com.chats.app.credentials"
    private static let account = "primaryMatrixAccount"
    private static let recoveryAccount = "primaryRecoveryKey"
    private static let backupVersionKey = "chats_last_restored_backup_version"

    static func save(credentials: MXCredentials) {
        guard let homeServer = credentials.homeServer,
              let userId = credentials.userId,
              let accessToken = credentials.accessToken else {
            return
        }

        let payload = SavedCredentials(
            homeServer: homeServer,
            userId: userId,
            accessToken: accessToken,
            deviceId: credentials.deviceId
        )

        guard let data = try? JSONEncoder().encode(payload) else { return }

        deleteCredentialsOnly()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load() -> MXCredentials? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let saved = try? JSONDecoder().decode(SavedCredentials.self, from: data) else {
            return nil
        }

        let credentials = MXCredentials(
            homeServer: saved.homeServer,
            userId: saved.userId,
            accessToken: saved.accessToken
        )
        credentials.deviceId = saved.deviceId
        return credentials
    }

    static func delete() {
        deleteCredentialsOnly()
        deleteRecoveryKey()
        deleteLastRestoredBackupVersion()
    }

    private static func deleteCredentialsOnly() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Recovery Key Storage (Keychain)

    static func saveRecoveryKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        deleteRecoveryKey()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: recoveryAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func loadRecoveryKey() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: recoveryAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func deleteRecoveryKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: recoveryAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - Last Restored Key Backup Version Cache

    static func saveLastRestoredBackupVersion(_ version: String) {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        UserDefaults.standard.set(trimmed, forKey: backupVersionKey)
    }

    static func loadLastRestoredBackupVersion() -> String? {
        return UserDefaults.standard.string(forKey: backupVersionKey)
    }

    static func deleteLastRestoredBackupVersion() {
        UserDefaults.standard.removeObject(forKey: backupVersionKey)
    }
}
