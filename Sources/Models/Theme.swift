import UIKit

/// Pengaturan tampilan bergaya WhatsApp yang mudah disesuaikan.
enum Theme {

    // MARK: - Ukuran Font (dapat diubah lewat Pengaturan)

    enum FontScale: Int, CaseIterable {
        case compact = 0
        case normal = 1
        case large = 2

        var title: String {
            switch self {
            case .compact: return "Kecil"
            case .normal: return "Normal"
            case .large: return "Besar (Nyaman)"
            }
        }

        var messageFontSize: CGFloat {
            switch self {
            case .compact: return 14
            case .normal: return 16
            case .large: return 18
            }
        }

        var listTitleFontSize: CGFloat {
            switch self {
            case .compact: return 15
            case .normal: return 16.5
            case .large: return 18
            }
        }

        var listSubtitleFontSize: CGFloat {
            switch self {
            case .compact: return 13
            case .normal: return 14
            case .large: return 15.5
            }
        }
    }

    private static let fontScaleKey = "beeperlite.fontScale"
    private static let hideSpacesKey = "beeperlite.hideSpaces"
    private static let hideEmptyRoomsKey = "beeperlite.hideEmptyRooms"

    static var currentFontScale: FontScale {
        get {
            let raw = UserDefaults.standard.integer(forKey: fontScaleKey)
            return FontScale(rawValue: raw) ?? .normal
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: fontScaleKey)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)
        }
    }

    static var hideSpaces: Bool {
        get {
            if UserDefaults.standard.object(forKey: hideSpacesKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: hideSpacesKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hideSpacesKey)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)
        }
    }

    static var hideEmptyRooms: Bool {
        get {
            if UserDefaults.standard.object(forKey: hideEmptyRoomsKey) == nil { return true }
            return UserDefaults.standard.bool(forKey: hideEmptyRoomsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hideEmptyRoomsKey)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)
        }
    }

    // MARK: - Palet Warna ala WhatsApp

    /// Hijau khas header WhatsApp (#075E54)
    static let waHeaderGreen = UIColor(red: 7/255, green: 94/255, blue: 84/255, alpha: 1)

    /// Hijau aksen badge & tombol kirim (#25D366)
    static let waAccentGreen = UIColor(red: 37/255, green: 211/255, blue: 102/255, alpha: 1)

    /// Hijau lebih gelap untuk tombol utama (#128C7E)
    static let waTealGreen = UIColor(red: 18/255, green: 140/255, blue: 126/255, alpha: 1)

    /// Latar belakang ruang obrolan klasik WhatsApp (#ECE5DD)
    static let waChatBackground = UIColor(red: 236/255, green: 229/255, blue: 221/255, alpha: 1)

    /// Bubble pesan keluar (#DCF8C6)
    static let waOutgoingBubble = UIColor(red: 220/255, green: 248/255, blue: 198/255, alpha: 1)

    /// Bubble pesan masuk (#FFFFFF)
    static let waIncomingBubble = UIColor.white

    /// Warna teks utama yang kontras dan nyaman dibaca
    static let primaryText = UIColor(red: 17/255, green: 27/255, blue: 33/255, alpha: 1)

    /// Warna teks sekunder / jam / preview (#667781)
    static let secondaryText = UIColor(red: 102/255, green: 119/255, blue: 129/255, alpha: 1)

    /// Garis pemisah daftar chat
    static let separatorColor = UIColor(red: 233/255, green: 237/255, blue: 239/255, alpha: 1)

    /// Warna banner peringatan verifikasi
    static let warningBackground = UIColor(red: 255/255, green: 243/255, blue: 205/255, alpha: 1)
    static let warningText = UIColor(red: 102/255, green: 77/255, blue: 3/255, alpha: 1)

    /// Warna avatar deterministik berdasarkan ID room / pengirim
    private static let avatarPalette: [UIColor] = [
        UIColor(red: 0/255, green: 150/255, blue: 136/255, alpha: 1),
        UIColor(red: 33/255, green: 150/255, blue: 243/255, alpha: 1),
        UIColor(red: 103/255, green: 58/255, blue: 183/255, alpha: 1),
        UIColor(red: 233/255, green: 30/255, blue: 99/255, alpha: 1),
        UIColor(red: 255/255, green: 152/255, blue: 0/255, alpha: 1),
        UIColor(red: 76/255, green: 175/255, blue: 80/255, alpha: 1),
        UIColor(red: 121/255, green: 85/255, blue: 72/255, alpha: 1),
        UIColor(red: 63/255, green: 81/255, blue: 181/255, alpha: 1)
    ]

    static func avatarColor(for identifier: String) -> UIColor {
        let hash = abs(identifier.hashValue)
        return avatarPalette[hash % avatarPalette.count]
    }

    static func initials(from name: String) -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "?" }
        let words = cleaned.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        if words.count >= 2, let first = words[0].first, let second = words[1].first {
            return String([first, second]).uppercased()
        }
        return String(cleaned.prefix(2)).uppercased()
    }

    // MARK: - Format Tanggal & Jam Ringan

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yy"
        return f
    }()

    private static let sectionDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateFormat = "d MMMM yyyy"
        return f
    }()

    static func formatChatListTimestamp(_ timestampMs: UInt64) -> String {
        guard timestampMs > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMs) / 1000.0)
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return timeFormatter.string(from: date)
        } else if cal.isDateInYesterday(date) {
            return "Kemarin"
        } else {
            return shortDateFormatter.string(from: date)
        }
    }

    static func formatMessageTime(_ timestampMs: UInt64) -> String {
        guard timestampMs > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMs) / 1000.0)
        return timeFormatter.string(from: date)
    }

    static func formatDayHeader(_ timestampMs: UInt64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(timestampMs) / 1000.0)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "HARI INI" }
        if cal.isDateInYesterday(date) { return "KEMARIN" }
        return sectionDateFormatter.string(from: date).uppercased()
    }
}

extension Notification.Name {
    static let themeDidChange = Notification.Name("BeeperLiteThemeDidChange")
}
