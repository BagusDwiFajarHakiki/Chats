import UIKit

/// Pengaturan tampilan Terang/Gelap (mengikuti iOS di iOS 13+ atau manual di iOS 12+) dan ukuran teks.
enum Theme {

    // MARK: - Mode Tema (Otomatis / Terang / Gelap)

    enum ThemeMode: Int, CaseIterable {
        case system = 0
        case light = 1
        case dark = 2

        var title: String {
            switch self {
            case .system: return "Otomatis"
            case .light: return "Terang"
            case .dark: return "Gelap"
            }
        }
    }

    // MARK: - Ukuran Font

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

    private static let themeModeKey = "chats.themeMode"
    private static let fontScaleKey = "chats.fontScale"
    private static let hideSpacesKey = "chats.hideSpaces"
    private static let hideEmptyRoomsKey = "chats.hideEmptyRooms"

    static var currentThemeMode: ThemeMode {
        get {
            let raw = UserDefaults.standard.integer(forKey: themeModeKey)
            return ThemeMode(rawValue: raw) ?? .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: themeModeKey)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)
        }
    }

    static var isDark: Bool {
        switch currentThemeMode {
        case .light:
            return false
        case .dark:
            return true
        case .system:
            if #available(iOS 13.0, *) {
                return UIScreen.main.traitCollection.userInterfaceStyle == .dark
            }
            return false
        }
    }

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
            if UserDefaults.standard.object(forKey: hideEmptyRoomsKey) == nil { return false }
            return UserDefaults.standard.bool(forKey: hideEmptyRoomsKey)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: hideEmptyRoomsKey)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)
        }
    }

    // MARK: - Palet Warna Dinamis (Light & Dark ala WhatsApp)

    static var waHeaderGreen: UIColor {
        return isDark
            ? UIColor(red: 31/255, green: 44/255, blue: 52/255, alpha: 1)   // #1F2C34
            : UIColor(red: 7/255, green: 94/255, blue: 84/255, alpha: 1)    // #075E54
    }

    static let waAccentGreen = UIColor(red: 37/255, green: 211/255, blue: 102/255, alpha: 1) // #25D366
    static let waTealGreen = UIColor(red: 18/255, green: 140/255, blue: 126/255, alpha: 1)  // #128C7E
    static let waReadBlue = UIColor(red: 83/255, green: 189/255, blue: 235/255, alpha: 1)   // #53BDEB

    static var waLinkBlue: UIColor {
        return isDark
            ? UIColor(red: 100/255, green: 181/255, blue: 246/255, alpha: 1) // #64B5F6
            : UIColor(red: 2/255, green: 126/255, blue: 181/255, alpha: 1)   // #027EB5
    }

    static var screenBackground: UIColor {
        return isDark
            ? UIColor(red: 17/255, green: 27/255, blue: 33/255, alpha: 1)   // #111B21
            : .white
    }

    static var groupedBackground: UIColor {
        return isDark
            ? UIColor(red: 11/255, green: 20/255, blue: 26/255, alpha: 1)   // #0B141A
            : UIColor(red: 244/255, green: 246/255, blue: 248/255, alpha: 1)
    }

    static var cardBackground: UIColor {
        return isDark
            ? UIColor(red: 31/255, green: 44/255, blue: 52/255, alpha: 1)   // #1F2C34
            : .white
    }

    static var inputBackground: UIColor {
        return isDark
            ? UIColor(red: 42/255, green: 57/255, blue: 66/255, alpha: 1)   // #2A3942
            : UIColor(red: 247/255, green: 249/255, blue: 250/255, alpha: 1)
    }

    static var waChatBackground: UIColor {
        return isDark
            ? UIColor(red: 11/255, green: 20/255, blue: 26/255, alpha: 1)   // #0B141A
            : UIColor(red: 236/255, green: 229/255, blue: 221/255, alpha: 1) // #ECE5DD
    }

    static var waOutgoingBubble: UIColor {
        return isDark
            ? UIColor(red: 0/255, green: 92/255, blue: 75/255, alpha: 1)    // #005C4B
            : UIColor(red: 220/255, green: 248/255, blue: 198/255, alpha: 1) // #DCF8C6
    }

    static var waIncomingBubble: UIColor {
        return isDark
            ? UIColor(red: 32/255, green: 44/255, blue: 51/255, alpha: 1)   // #202C33
            : .white
    }

    static var primaryText: UIColor {
        return isDark
            ? UIColor(red: 233/255, green: 237/255, blue: 239/255, alpha: 1) // #E9EDEF
            : UIColor(red: 17/255, green: 27/255, blue: 33/255, alpha: 1)    // #111B21
    }

    static var secondaryText: UIColor {
        return isDark
            ? UIColor(red: 134/255, green: 150/255, blue: 160/255, alpha: 1) // #8696A0
            : UIColor(red: 102/255, green: 119/255, blue: 129/255, alpha: 1) // #667781
    }

    static var separatorColor: UIColor {
        return isDark
            ? UIColor(red: 34/255, green: 46/255, blue: 53/255, alpha: 1)   // #222E35
            : UIColor(red: 233/255, green: 237/255, blue: 239/255, alpha: 1)
    }

    static var linkCardBackground: UIColor {
        return isDark
            ? UIColor(white: 1.0, alpha: 0.08)
            : UIColor(white: 0.95, alpha: 0.9)
    }

    static var mediaButtonBackground: UIColor {
        return isDark
            ? UIColor(white: 1.0, alpha: 0.09)
            : UIColor(red: 240/255, green: 244/255, blue: 242/255, alpha: 1)
    }

    static var dayPillBackground: UIColor {
        return isDark
            ? UIColor(red: 31/255, green: 44/255, blue: 52/255, alpha: 0.95)
            : UIColor.white.withAlphaComponent(0.92)
    }

    static var warningBackground: UIColor {
        return isDark
            ? UIColor(red: 66/255, green: 52/255, blue: 18/255, alpha: 1)
            : UIColor(red: 255/255, green: 243/255, blue: 205/255, alpha: 1)
    }

    static var warningText: UIColor {
        return isDark
            ? UIColor(red: 255/255, green: 224/255, blue: 130/255, alpha: 1)
            : UIColor(red: 102/255, green: 77/255, blue: 3/255, alpha: 1)
    }

    static var recordingBarBackground: UIColor {
        return isDark
            ? UIColor(red: 58/255, green: 25/255, blue: 25/255, alpha: 1)
            : UIColor(red: 255/255, green: 242/255, blue: 242/255, alpha: 1)
    }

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

    enum KeyboardMode: Int {
        case system = 0
        case qwerty = 1
        case t9 = 2
    }

    private static let keyboardModeKey = "chats_keyboard_mode"

    static var keyboardMode: KeyboardMode {
        get {
            let raw = UserDefaults.standard.integer(forKey: keyboardModeKey)
            return KeyboardMode(rawValue: raw) ?? .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: keyboardModeKey)
        }
    }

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

    private static let weekdayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "id_ID")
        f.dateFormat = "EEEE"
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
        if cal.isDateInToday(date) { return "Hari Ini" }
        if cal.isDateInYesterday(date) { return "Kemarin" }
        let startOfDate = cal.startOfDay(for: date)
        let startOfToday = cal.startOfDay(for: Date())
        if let daysAgo = cal.dateComponents([.day], from: startOfDate, to: startOfToday).day,
           daysAgo >= 2 && daysAgo < 7 {
            return weekdayDateFormatter.string(from: date).capitalized
        }
        return sectionDateFormatter.string(from: date)
    }
}

extension Notification.Name {
    static let themeDidChange = Notification.Name("ChatsThemeDidChange")
}
