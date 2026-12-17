import UIKit
import MatrixSDK

final class VerificationViewController: UIViewController {

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "Verifikasi Perangkat (E2EE)"
        l.font = UIFont.boldSystemFont(ofSize: 19)
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let statusLabel: UILabel = {
        let l = UILabel()
        l.font = UIFont.systemFont(ofSize: 14)
        l.textAlignment = .center
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let statusIconView: UIImageView = {
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.isHidden = true
        iv.translatesAutoresizingMaskIntoConstraints = false
        return iv
    }()

    private let emojiLabel: UILabel = {
        let l = UILabel()
        l.font = UIFont.systemFont(ofSize: 22)
        l.textAlignment = .center
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let confirmButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Emoji Cocok & Verifikasi", for: .normal)
        b.titleLabel?.font = UIFont.boldSystemFont(ofSize: 16)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = Theme.waTealGreen
        b.layer.cornerRadius = 10
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let cancelButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Tutup / Batal", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 15)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private var didCompleteVerification = false

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()

        confirmButton.addTarget(self, action: #selector(handleConfirm), for: .touchUpInside)
        cancelButton.addTarget(self, action: #selector(handleCancel), for: .touchUpInside)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshUI),
            name: .matrixVerificationUpdated,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applyTheme),
            name: .themeDidChange,
            object: nil
        )
        applyTheme()
        refreshUI()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.screenBackground
        titleLabel.textColor = Theme.primaryText
        statusLabel.textColor = Theme.secondaryText
        emojiLabel.textColor = Theme.primaryText
        cancelButton.setTitleColor(Theme.secondaryText, for: .normal)
    }

    private func setupLayout() {
        let stack = UIStackView(arrangedSubviews: [titleLabel, statusLabel, statusIconView, emojiLabel, confirmButton, cancelButton])
        stack.axis = .vertical
        stack.spacing = 16
        stack.alignment = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),
            statusIconView.heightAnchor.constraint(equalToConstant: 48),
            confirmButton.heightAnchor.constraint(equalToConstant: 46),
            cancelButton.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    @objc private func refreshUI() {
        if didCompleteVerification { return }

        guard let tx = MatrixService.shared.activeSASTransaction else {
            if let cancelMsg = MatrixService.shared.lastVerificationErrorMessage {
                statusLabel.text = cancelMsg
                emojiLabel.text = ""
                emojiLabel.isHidden = true
                let errColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
                statusIconView.image = IconFactory.crossCircle(size: 46, color: errColor)
                statusIconView.tintColor = errColor
                statusIconView.isHidden = false
            } else {
                statusLabel.text = "Menunggu respons dari aplikasi Beeper di HP utama / desktop..."
                emojiLabel.text = ""
                emojiLabel.isHidden = true
                statusIconView.isHidden = true
            }
            confirmButton.isHidden = true
            return
        }

        switch tx.state {
        case MXSASTransactionStateIncomingShowAccept,
             MXSASTransactionStateOutgoingWaitForPartnerToAccept,
             MXSASTransactionStateWaitForPartnerKey:
            statusLabel.text = "Sedang bertukar kunci verifikasi dengan perangkat Beeper lain..."
            emojiLabel.text = ""
            emojiLabel.isHidden = true
            statusIconView.isHidden = true
            confirmButton.isHidden = true

        case MXSASTransactionStateShowSAS:
            statusLabel.text = "Cocokkan 7 emoji di bawah ini dengan yang muncul di Beeper HP utamamu:"
            let emojis = (tx.sasEmoji ?? []).map { "\($0.emoji) \($0.name)" }.joined(separator: "   ")
            emojiLabel.text = emojis.isEmpty ? (tx.sasDecimal ?? "") : emojis
            emojiLabel.isHidden = false
            statusIconView.isHidden = true
            confirmButton.isHidden = false

        case MXSASTransactionStateWaitForPartnerToConfirm:
            statusLabel.text = "Terkonfirmasi di sisi ini. Menunggu konfirmasi di perangkat Beeper utama..."
            statusIconView.isHidden = true
            confirmButton.isHidden = true

        case MXSASTransactionStateVerified:
            didCompleteVerification = true
            statusLabel.text = "Perangkat berhasil diverifikasi! Pesan terenkripsi akan segera terbuka."
            emojiLabel.text = ""
            emojiLabel.isHidden = true
            statusIconView.image = IconFactory.checkCircle(size: 46, color: Theme.waAccentGreen)
            statusIconView.tintColor = Theme.waAccentGreen
            statusIconView.isHidden = false
            confirmButton.isHidden = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.dismiss(animated: true) {
                    MatrixService.shared.activeSASTransaction = nil
                }
            }

        case MXSASTransactionStateCancelled, MXSASTransactionStateCancelledByMe, MXSASTransactionStateError:
            let detail = tx.reasonCancelCode?.humanReadable ?? MatrixService.shared.lastVerificationErrorMessage
            statusLabel.text = detail != nil ? "Verifikasi dibatalkan: \(detail!)" : "Verifikasi dibatalkan atau gagal. Silakan coba lagi."
            emojiLabel.text = ""
            emojiLabel.isHidden = true
            let errColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
            statusIconView.image = IconFactory.crossCircle(size: 46, color: errColor)
            statusIconView.tintColor = errColor
            statusIconView.isHidden = false
            confirmButton.isHidden = true

        default:
            statusLabel.text = "Memproses verifikasi..."
            statusIconView.isHidden = true
            confirmButton.isHidden = true
        }
    }

    @objc private func handleConfirm() {
        MatrixService.shared.activeSASTransaction?.confirmSASMatch()
        refreshUI()
    }

    @objc private func handleCancel() {
        if !didCompleteVerification {
            MatrixService.shared.cancelActiveVerification()
        } else {
            MatrixService.shared.activeSASTransaction = nil
        }
        dismiss(animated: true)
    }
}
