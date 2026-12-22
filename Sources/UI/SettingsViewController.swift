import UIKit

final class SettingsViewController: UITableViewController {

    private enum Section: Int, CaseIterable {
        case account
        case appearance
        case chatsBehavior
        case session
    }

    init() {
        super.init(style: .grouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var prefersStatusBarHidden: Bool { return true }

    private let customStatusBar = CustomStatusBarView(title: "Pengaturan")
    private var highlightedIndex = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Pengaturan"
        tableView.contentInset.top = 24
        tableView.scrollIndicatorInsets.top = 24
        customStatusBar.isHidden = true
        customStatusBar.frame = CGRect(x: 0, y: -24, width: tableView.bounds.width, height: 22)
        tableView.addSubview(customStatusBar)
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadTable), name: .chatPreferencesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadTable), name: .matrixVerificationUpdated, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadTable), name: .matrixKeysRestored, object: nil)
        applyTheme()
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        customStatusBar.frame = CGRect(
            x: 0,
            y: scrollView.contentOffset.y,
            width: scrollView.bounds.width,
            height: 22
        )
        tableView.bringSubviewToFront(customStatusBar)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        KeyboardShellViewController.shared?.setStatusBarTitle("Pengaturan")
        KeyboardShellViewController.shared?.applyShellTheme()
        bindSharedKeyboard()
        MatrixService.shared.refreshCrossSigningState()
        tableView.reloadData()
    }

    private func bindSharedKeyboard() {
        guard let shell = KeyboardShellViewController.shared else { return }
        shell.updateKeyboardVisibility()
        let kb = shell.keyboardView
        kb.setInChatMode(false)
        kb.onScrollDelta = nil
        kb.onInsertText = { _ in }
        kb.onDeleteBackward = {}
        kb.onReplaceLastCharacter = { _ in }
        kb.onReturn = {}
        kb.onShortcutSelect = { [weak self] in
            self?.activateHighlightedSetting()
        }
        kb.onShortcutSettings = {}
        kb.onShortcutBack = { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
        kb.onScrollUp = { [weak self] in
            self?.moveSettingHighlight(delta: -1)
        }
        kb.onScrollDown = { [weak self] in
            self?.moveSettingHighlight(delta: 1)
        }
    }

    private func allSettingIndexPaths() -> [IndexPath] {
        var list: [IndexPath] = []
        for s in 0..<numberOfSections(in: tableView) {
            for r in 0..<tableView(tableView, numberOfRowsInSection: s) {
                list.append(IndexPath(row: r, section: s))
            }
        }
        return list
    }

    private func moveSettingHighlight(delta: Int) {
        let paths = allSettingIndexPaths()
        guard !paths.isEmpty else { return }
        highlightedIndex = min(max(0, highlightedIndex + delta), paths.count - 1)
        let ip = paths[highlightedIndex]
        tableView.selectRow(at: ip, animated: true, scrollPosition: .middle)
    }

    private func activateHighlightedSetting() {
        let paths = allSettingIndexPaths()
        guard !paths.isEmpty else { return }
        let ip = paths[min(max(0, highlightedIndex), paths.count - 1)]
        tableView(tableView, didSelectRowAt: ip)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    @objc private func applyTheme() {
        tableView.backgroundColor = Theme.groupedBackground
        tableView.separatorColor = Theme.separatorColor
        tableView.reloadData()
    }

    @objc private func reloadTable() {
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .account: return 4
        case .appearance: return 1
        case .chatsBehavior: return 1
        case .session: return 1
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .account: return "Akun & Keamanan"
        case .appearance: return "Tampilan"
        case .chatsBehavior: return "Chat"
        case .session: return "Sesi"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if Section(rawValue: section) == .chatsBehavior {
            return "Jika dimatikan, chat yang diarsipkan akan keluar kembali ke halaman awal saat ada pesan baru—kecuali chat yang juga disenyapkan (tetap tersembunyi di arsip)."
        }
        return nil
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .value1, reuseIdentifier: nil)
        cell.backgroundColor = Theme.cardBackground
        cell.textLabel?.font = UIFont.systemFont(ofSize: 15)
        cell.textLabel?.textColor = Theme.primaryText
        cell.detailTextLabel?.font = UIFont.systemFont(ofSize: 14)
        let selView = UIView()
        selView.backgroundColor = Theme.isDark
            ? Theme.waTealGreen.withAlphaComponent(0.32)
            : Theme.waTealGreen.withAlphaComponent(0.14)
        cell.selectedBackgroundView = selView
        cell.detailTextLabel?.textColor = Theme.secondaryText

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
                cell.detailTextLabel?.text = verified ? "Terverifikasi" : "Belum Verifikasi"
                cell.detailTextLabel?.textColor = verified ? Theme.waTealGreen : Theme.warningText
                cell.selectionStyle = .none
            } else if indexPath.row == 2 {
                let verified = MatrixService.shared.isCurrentDeviceVerified
                cell.textLabel?.text = "Verifikasi Emoji via Beeper"
                if verified {
                    cell.textLabel?.textColor = Theme.secondaryText
                    cell.detailTextLabel?.text = "Sudah Terverifikasi"
                    cell.detailTextLabel?.textColor = Theme.waTealGreen
                    cell.accessoryType = .checkmark
                    cell.tintColor = Theme.waTealGreen
                    cell.selectionStyle = .none
                } else {
                    cell.textLabel?.textColor = Theme.waTealGreen
                    cell.detailTextLabel?.text = "Ketuk untuk verifikasi"
                    cell.detailTextLabel?.textColor = Theme.secondaryText
                    cell.accessoryType = .disclosureIndicator
                    cell.selectionStyle = .default
                }
            } else {
                cell.textLabel?.text = "Recovery Key"
                if let saved = CredentialStore.loadRecoveryKey() {
                    let preview: String
                    if saved.count > 10 {
                        preview = "\(saved.prefix(4))••••\(saved.suffix(4))"
                    } else {
                        preview = "Tersimpan"
                    }
                    cell.detailTextLabel?.text = preview
                    cell.detailTextLabel?.textColor = Theme.waTealGreen
                } else {
                    cell.detailTextLabel?.text = "Belum diisi"
                    cell.detailTextLabel?.textColor = Theme.secondaryText
                }
                cell.accessoryType = .disclosureIndicator
            }

        case .chatsBehavior:
            cell.textLabel?.text = "Pertahankan Chat di Arsip"
            let toggle = UISwitch()
            toggle.onTintColor = Theme.waAccentGreen
            toggle.isOn = ChatPreferences.shared.keepArchivedChats
            toggle.addTarget(self, action: #selector(toggleKeepArchived(_:)), for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none

        case .appearance:
            cell.textLabel?.text = "Tema Tampilan"
            cell.detailTextLabel?.text = Theme.currentThemeMode.title
            cell.accessoryType = .disclosureIndicator

        case .session:
            cell.textLabel?.text = "Keluar (Logout)"
            cell.textLabel?.textColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch Section(rawValue: indexPath.section)! {
        case .account:
            if indexPath.row == 2 {
                guard !MatrixService.shared.isCurrentDeviceVerified else { return }
                startSelfVerification()
            } else if indexPath.row == 3 {
                handleRecoveryKeyTap()
            }

        case .chatsBehavior:
            break

        case .appearance:
            pickThemeMode()

        case .session:
            confirmLogout()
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

    private func handleRecoveryKeyTap() {
        if let saved = CredentialStore.loadRecoveryKey() {
            let alert = UIAlertController(
                title: "Recovery Key Tersimpan",
                message: saved,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Salin", style: .default) { _ in
                UIPasteboard.general.string = saved
            })
            alert.addAction(UIAlertAction(title: "Ganti / Pulihkan Ulang", style: .default) { [weak self] _ in
                self?.promptRecoveryKey()
            })
            alert.addAction(UIAlertAction(title: "Tutup", style: .cancel))
            present(alert, animated: true)
            return
        }
        promptRecoveryKey()
    }

    private func promptRecoveryKey() {
        let alert = UIAlertController(
            title: "Pulihkan Kunci Beeper",
            message: "Masukkan Beeper Recovery Code (format EsT...) untuk membuka riwayat pesan terenkripsi.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "EsT... (Recovery Key)"
            tf.autocapitalizationType = .none
            tf.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Pulihkan", style: .default) { [weak self] _ in
            guard let key = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return }
            self?.runBackupRestore(secret: key, isRecoveryKey: true)
        })
        present(alert, animated: true)
    }

    private func runBackupRestore(secret: String, isRecoveryKey: Bool) {
        MatrixService.shared.restoreBackup(recoveryKeyOrPassphrase: secret, isRecoveryKey: isRecoveryKey) { [weak self] result in
            switch result {
            case .success(let message):
                self?.tableView.reloadData()
                self?.showAlert(title: "Berhasil", message: message)
            case .failure(let error):
                self?.showAlert(title: "Gagal Memulihkan", message: error.localizedDescription)
            }
        }
    }

    private func pickThemeMode() {
        let sheet = UIAlertController(title: "Tema Tampilan", message: nil, preferredStyle: .actionSheet)
        for mode in Theme.ThemeMode.allCases {
            sheet.addAction(UIAlertAction(title: mode.title, style: .default) { _ in
                Theme.currentThemeMode = mode
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
    }

    private func pickKeyboardMode() {
        let sheet = UIAlertController(title: "Mode Keyboard", message: nil, preferredStyle: .actionSheet)
        let options: [(String, Theme.KeyboardMode)] = [
            ("Sistem (Gboard)", .system),
            ("Kustom QWERTY", .qwerty),
            ("Kustom T9", .t9)
        ]
        for (label, mode) in options {
            let prefix = (Theme.keyboardMode == mode) ? "✓ " : ""
            sheet.addAction(UIAlertAction(title: "\(prefix)\(label)", style: .default) { [weak self] _ in
                Theme.keyboardMode = mode
                KeyboardShellViewController.shared?.updateKeyboardVisibility()
                self?.tableView.reloadData()
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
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

    @objc private func toggleKeepArchived(_ sender: UISwitch) {
        ChatPreferences.shared.keepArchivedChats = sender.isOn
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
        alert.addAction(UIAlertAction(title: "Keluar", style: .destructive) { [weak self] _ in
            let loading = UIAlertController(title: nil, message: "Keluar...", preferredStyle: .alert)
            self?.present(loading, animated: true) {
                MatrixService.shared.logout {
                    loading.dismiss(animated: false)
                }
            }
        })
        present(alert, animated: true)
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
