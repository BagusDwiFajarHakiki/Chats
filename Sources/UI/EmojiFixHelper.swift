import UIKit

/// Helper untuk fix emoji rendering di seluruh aplikasi
struct EmojiFixHelper {
    
    /// Font yang support emoji dengan fallback
    static func emojiFont(size: CGFloat) -> UIFont {
        if #available(iOS 13.0, *) {
            // Prioritas: AppleColorEmoji > Segoe UI Symbol > system
            if let font = UIFont(name: "AppleColorEmoji", size: size) {
                return font
            }
            if let font = UIFont(name: "Segoe UI Symbol", size: size) {
                return font
            }
        } else {
            // iOS 12 fallback — coba AppleColorEmoji dulu
            if let font = UIFont(name: "AppleColorEmoji", size: size) {
                return font
            }
        }
        return UIFont.systemFont(ofSize: size)
    }
    
    /// Pastikan text dengan emoji render dengan benar
    static func setupEmojiLabel(_ label: UILabel, fontSize: CGFloat) {
        label.font = emojiFont(size: fontSize)
        label.adjustsFontSizeToFitWidth = false
        label.lineBreakMode = .byTruncatingTail
    }
    
    /// Pastikan button dengan emoji render dengan benar
    static func setupEmojiButton(_ button: UIButton, fontSize: CGFloat) {
        button.titleLabel?.font = emojiFont(size: fontSize)
        button.titleLabel?.adjustsFontSizeToFitWidth = false
    }
}
