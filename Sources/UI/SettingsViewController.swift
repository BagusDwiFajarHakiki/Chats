import UIKit

final class SettingsViewController: UITableViewController {

    private enum Section: Int, CaseIterable {
        case account
        case appearance
        case session
    }

    init() {
        super.init(style: .grouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Pengaturan"
        tableView.backgroundColor = UIColor(red: 242/255, green: 244/255, blue: 245/255, alpha: 1)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .account: return 4
        case .appearance: return 3
        case .session: return 2
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .account: return "Akun & Enkripsi (Beeper)"
        case .appearance: return "Tampilan & Ringankan Daftar Chat"
        case .session: return "Penyimpanan & Sesi"
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15)
        cell.detailTextLabel?.font = UIFont.systemFont(ofSize: 14)

        switch Section(rawValue: indexPath.section)! {
        case .account:
            let session = MatrixService.shared.session
            if indexPath.row == 0 {
                cell.textLabel?.text = "Matrix ID"
                cell.detailTextLabel?.text = session?.myUserId ?? "-"
                cell.selectionStyle = .none
            } else if indexPath.row == 1 {
                cell.textLabel?.text = "Status Perangkat"
                let verified = MatrixService.shared.isCurrentDeviceVerified
                cell.detailTextLabel?.text = verified ? "Terverifikasi ✅" : "Belum Verifikasi ⚠️"
                cell.selectionStyle = .none
            } else if indexPath.row == 2 {
                cell.textLabel?.text = "Verifikasi Emoji via Beeper"
                cell.textLabel?.textColor = Theme.waTealGreen
                cell.accessoryType = .disclosureIndicator
            } else {
                cell.textLabel?.text = "Pulihkan Key Backup (Recovery Key)"
                cell.textLabel?.textColor = Theme.waTealGreen
                cell.accessoryType = .disclosureIndicator
            }

        case .appearance:
            if indexPath.row == 0 {
                cell.textLabel?.text = "Ukuran Teks"
                cell.detailTextLabel?.text = Theme.currentFontScale.title
                cell.accessoryType = .disclosureIndicator
            } else if indexPath.row == 1 {
                cell.textLabel?.text = "Sembunyikan Room Space"
                let toggle = UISwitch()
                toggle.onTintColor = Theme.waAccentGreen
                toggle.isOn = Theme.hideSpaces
                toggle.addTarget(self, action: #selector(toggleHideSpaces(_:)), for: .valueChanged)
                cell.accessoryView = toggle
                cell.selectionStyle = .none
            } else {
                cell.textLabel?.text = "Sembunyikan Chat Kosong"
                let toggle = UISwitch()
                toggle.onTintColor = Theme.waAccentGreen
                toggle.isOn = Theme.hideEmptyRooms
                toggle.addTarget(self, action: #selector(toggleHideEmpty(_:)), for: .valueChanged)
                cell.accessoryView = toggle
                cell.selectionStyle = .none
            }

        case .session:
            if indexPath.row == 0 {
                cell.textLabel?.text = "Bersihkan Cache & Sinkron Ulang"
                cell.textLabel?.textColor = Theme.primaryText
            } else {
                cell.textLabel?.text = "Keluar (Logout)"
                cell.textLabel?.textColor = .red
            }
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Section(rawValue: indexPath.section)! {
        case .account:
            if indexPath.row == 2 {
                startSelfVerification()
            } else if indexPath.row == 3 {
                promptRecoveryKey()
            }

        case .appearance:
            if indexPath.row == 0 {
                pickFontScale()
            }

        case .session:
            if indexPath.row == 0 {
                confirmResync()
            } else {
                confirmLogout()
            }
        }
    }

    private func startSelfVerification() {
        MatrixService.shared.requestSelfVerification { [weak self] result in
            switch result {
            case .success:
                let vc = VerificationViewController()
                self?.present(vc, animated: true)
            case .failure(let error):
                self?.showAlert(title: "Verifikasi", message: error.localizedDescription)
            }
        }
    }

    private func promptRecoveryKey() {
        let alert = UIAlertController(
            title: "Pulihkan Key Backup",
            message: "Masukkan Beeper Recovery Code / Security Key kamu untuk membuka riwayat pesan lama.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "EsT... atau passphrase"
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Pulihkan (Recovery Key)", style: .default) { [weak self] _ in
            guard let key = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
            self?.runBackupRestore(secret: key, isRecoveryKey: true)
        })
        alert.addAction(UIAlertAction(title: "Pulihkan (Passphrase)", style: .default) { [weak self] _ in
            guard let key = alert.textFields?.first?.text, !key.isEmpty else { return }
            self?.runBackupRestore(secret: key, isRecoveryKey: false)
        })
        present(alert, animated: true)
    }

    private func runBackupRestore(secret: String, isRecoveryKey: Bool) {
        MatrixService.shared.restoreBackup(recoveryKeyOrPassphrase: secret, isRecoveryKey: isRecoveryKey) { [weak self] result in
            switch result {
            case .success(let counts):
                self?.showAlert(title: "Berhasil", message: "Berhasil memulihkan \(counts.1) dari \(counts.0) kunci pesan.")
            case .failure(let error):
                self?.showAlert(title: "Gagal", message: error.localizedDescription)
            }
        }
    }

    private func pickFontScale() {
        let sheet = UIAlertController(title: "Ukuran Teks", message: nil, preferredStyle: .actionSheet)
        for scale in Theme.FontScale.allCases {
            sheet.addAction(UIAlertAction(title: scale.title, style: .default) { [weak self] _ in
                Theme.currentFontScale = scale
                self?.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
    }

    @objc private func toggleHideSpaces(_ sender: UISwitch) {
        Theme.hideSpaces = sender.isOn
    }

    @objc private func toggleHideEmpty(_ sender: UISwitch) {
        Theme.hideEmptyRooms = sender.isOn
    }

    private func confirmResync() {
        let alert = UIAlertController(
            title: "Sinkron Ulang?",
            message: "Cache pesan lokal akan dibersihkan lalu diunduh ulang dari server.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Lanjutkan", style: .destructive) { [weak self] _ in
            MatrixService.shared.clearLocalCacheAndResync()
            self?.navigationController?.popViewController(animated: true)
        })
        present(alert, animated: true)
    }

    private func confirmLogout() {
        let alert = UIAlertController(title: "Keluar dari Chats?", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Keluar", style: .destructive) { _ in
            MatrixService.shared.logout()
        })
        present(alert, animated: true)
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
