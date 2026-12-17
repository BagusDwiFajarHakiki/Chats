import UIKit
import MatrixSDK

final class ChatListViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let topSearchBar = UISearchBar()
    private let verificationBanner = UIButton(type: .system)
    private let syncTitleLabel = UILabel()
    private var isSearchActive = false

    private var activeRooms: [MXRoom] = []
    private var archivedRooms: [MXRoom] = []
    private var bannerHeightConstraint: NSLayoutConstraint?
    private var isVisible = false
    private var needsReloadWhenVisible = false
    private var lastAppliedThemeDark: Bool?

    override func viewDidLoad() {
        super.viewDidLoad()
        setupNavigationBar()
        setupSearchBar()
        setupVerificationBanner()
        setupTableView()
        registerNotifications()
        applyTheme()
        reloadRooms()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isVisible = true
        if lastAppliedThemeDark != Theme.isDark {
            applyTheme()
        }
        if needsReloadWhenVisible || activeRooms.isEmpty {
            needsReloadWhenVisible = false
            reloadRooms()
        } else {
            updateSyncTitle()
            updateVerificationBanner()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        if isSearchActive {
            topSearchBar.resignFirstResponder()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    @objc private func applyTheme() {
        lastAppliedThemeDark = Theme.isDark
        view.backgroundColor = Theme.screenBackground
        tableView.backgroundColor = Theme.screenBackground
        tableView.separatorColor = Theme.separatorColor
        verificationBanner.backgroundColor = Theme.warningBackground
        verificationBanner.setTitleColor(Theme.warningText, for: .normal)
        applySearchFieldTheme()
        tableView.reloadData()
    }

    private func applySearchFieldTheme() {
        if let tf = topSearchBar.value(forKey: "searchField") as? UITextField {
            tf.backgroundColor = Theme.inputBackground
            tf.textColor = Theme.primaryText
        }
    }

    private func setupNavigationBar() {
        // Hilangkan teks "Chats" di tombol kembali saat masuk ke ruang chat
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "", style: .plain, target: nil, action: nil)

        if isSearchActive {
            navigationItem.leftBarButtonItem = nil
            navigationItem.titleView = topSearchBar
            let cancelBtn = UIBarButtonItem(title: "Batal", style: .plain, target: self, action: #selector(closeSearch))
            cancelBtn.tintColor = .white
            navigationItem.rightBarButtonItems = [cancelBtn]
            return
        }

        // Posisi kiri atas: teks "Chats"
        let brandLabel = UILabel()
        brandLabel.text = "Chats"
        brandLabel.font = UIFont.systemFont(ofSize: 21, weight: .bold)
        brandLabel.textColor = .white
        brandLabel.sizeToFit()
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: brandLabel)

        // Posisi tengah: "Menyinkronkan..." hanya saat sinkronisasi, kosong jika sudah terhubung
        syncTitleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        syncTitleLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        syncTitleLabel.textAlignment = .center
        syncTitleLabel.text = ""
        navigationItem.titleView = syncTitleLabel

        // Posisi kanan atas: ikon Cari di kiri ikon Settings (index 0 paling kanan di UIKit)
        let gearButton = UIBarButtonItem(
            image: IconFactory.gear(size: 22, color: .white),
            style: .plain,
            target: self,
            action: #selector(openSettings)
        )
        let searchButton = UIBarButtonItem(
            image: IconFactory.search(size: 20, color: .white),
            style: .plain,
            target: self,
            action: #selector(openSearch)
        )
        navigationItem.rightBarButtonItems = [gearButton, searchButton]
    }

    private func setupSearchBar() {
        topSearchBar.delegate = self
        topSearchBar.placeholder = "Cari chat..."
        topSearchBar.searchBarStyle = .minimal
        topSearchBar.tintColor = Theme.waTealGreen
        topSearchBar.frame = CGRect(x: 0, y: 0, width: max(200, UIScreen.main.bounds.width - 96), height: 36)
        applySearchFieldTheme()
    }

    @objc private func openSearch() {
        isSearchActive = true
        topSearchBar.frame = CGRect(x: 0, y: 0, width: max(200, UIScreen.main.bounds.width - 96), height: 36)
        setupNavigationBar()
        updateSyncTitle()
        DispatchQueue.main.async { [weak self] in
            self?.topSearchBar.becomeFirstResponder()
        }
    }

    @objc private func closeSearch() {
        topSearchBar.resignFirstResponder()
        topSearchBar.text = ""
        isSearchActive = false
        setupNavigationBar()
        reloadRooms()
    }

    private func setupVerificationBanner() {
        verificationBanner.backgroundColor = Theme.warningBackground
        verificationBanner.setTitleColor(Theme.warningText, for: .normal)
        verificationBanner.titleLabel?.font = UIFont.boldSystemFont(ofSize: 12.5)
        verificationBanner.titleLabel?.numberOfLines = 2
        verificationBanner.titleLabel?.textAlignment = .center
        verificationBanner.setTitle("Perangkat belum diverifikasi — Ketuk untuk verifikasi emoji E2EE", for: .normal)
        verificationBanner.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        verificationBanner.addTarget(self, action: #selector(handleVerifyBannerTap), for: .touchUpInside)
        verificationBanner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(verificationBanner)

        let heightConstraint = verificationBanner.heightAnchor.constraint(equalToConstant: 0)
        bannerHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            verificationBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            verificationBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            verificationBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            heightConstraint
        ])
    }

    private func setupTableView() {
        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ChatListCell.self, forCellReuseIdentifier: ChatListCell.reuseId)
        tableView.register(ArchivedEntryCell.self, forCellReuseIdentifier: ArchivedEntryCell.reuseId)
        tableView.separatorColor = Theme.separatorColor
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 78, bottom: 0, right: 0)
        tableView.tableFooterView = UIView()

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleRowLongPress(_:)))
        tableView.addGestureRecognizer(longPress)

        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: verificationBanner.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(reloadRooms), name: .matrixRoomsUpdated, object: nil)
        nc.addObserver(self, selector: #selector(handleThemeUpdate), name: .themeDidChange, object: nil)
        nc.addObserver(self, selector: #selector(reloadRooms), name: .chatPreferencesDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSessionStateChange), name: .matrixSessionStateChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleVerificationUpdate), name: .matrixVerificationUpdated, object: nil)
    }

    @objc private func handleThemeUpdate() {
        applyTheme()
        reloadRooms()
    }

    @objc private func reloadRooms() {
        if !isVisible && !activeRooms.isEmpty {
            needsReloadWhenVisible = true
            return
        }
        needsReloadWhenVisible = false
        let query = topSearchBar.text ?? ""
        activeRooms = MatrixService.shared.activeChatRooms(searchQuery: query)
        archivedRooms = query.isEmpty ? MatrixService.shared.archivedChatRooms() : []
        tableView.reloadData()
        updateSyncTitle()
        updateVerificationBanner()
    }

    @objc private func handleSessionStateChange() {
        updateSyncTitle()
        updateVerificationBanner()
    }

    @objc private func handleVerificationUpdate() {
        updateVerificationBanner()
        if MatrixService.shared.activeSASTransaction != nil && presentedViewController == nil {
            let vc = VerificationViewController()
            present(vc, animated: true)
        }
    }

    private func updateSyncTitle() {
        let isSyncing: Bool
        if MatrixService.shared.isSyncingInitialData {
            isSyncing = true
        } else if let session = MatrixService.shared.session {
            switch session.state {
            case .syncInProgress, .backgroundSyncInProgress, .initialised, .storeDataReady:
                isSyncing = true
            default:
                isSyncing = false
            }
        } else {
            isSyncing = false
        }

        syncTitleLabel.text = isSyncing ? "Menyinkronkan..." : ""
        syncTitleLabel.sizeToFit()
    }

    private func updateVerificationBanner() {
        let shouldShow = MatrixService.shared.session?.crypto != nil && !MatrixService.shared.isCurrentDeviceVerified
        bannerHeightConstraint?.constant = shouldShow ? 42 : 0
        verificationBanner.isHidden = !shouldShow
    }

    @objc private func handleVerifyBannerTap() {
        MatrixService.shared.requestSelfVerification { [weak self] result in
            switch result {
            case .success:
                let vc = VerificationViewController()
                self?.present(vc, animated: true)
            case .failure(let error):
                let alert = UIAlertController(title: "Verifikasi", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                self?.present(alert, animated: true)
            }
        }
    }

    @objc private func openSettings() {
        let vc = SettingsViewController()
        navigationController?.pushViewController(vc, animated: true)
    }

    @objc private func handleRowLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let point = gesture.location(in: tableView)
        guard let indexPath = tableView.indexPathForRow(at: point),
              indexPath.section == 1 else { return }
        let room = activeRooms[indexPath.row]
        showRoomActionMenu(for: room)
    }

    private func showRoomActionMenu(for room: MXRoom) {
        let prefs = ChatPreferences.shared
        let name = MatrixService.shared.displayName(for: room)
        let isPinned = prefs.isPinned(room)
        let isMuted = prefs.isMuted(room)

        let sheet = UIAlertController(title: name, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: isPinned ? "Lepas Pin Chat" : "Pin Chat", style: .default) { _ in
            prefs.togglePin(room)
        })
        sheet.addAction(UIAlertAction(title: isMuted ? "Bunyikan Chat" : "Senyapkan Chat", style: .default) { _ in
            prefs.toggleMute(room)
        })
        sheet.addAction(UIAlertAction(title: "Arsipkan Chat", style: .default) { _ in
            prefs.setArchived(room, archived: true)
        })
        sheet.addAction(UIAlertAction(title: "Hapus Chat", style: .destructive) { [weak self] _ in
            self?.confirmRemoveRoom(room)
        })
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
    }

    private func confirmRemoveRoom(_ room: MXRoom) {
        let name = MatrixService.shared.displayName(for: room)
        let alert = UIAlertController(
            title: "Hapus Chat \"\(name)\"?",
            message: "Pilih 'Sembunyikan' untuk menghapus dari daftar Chats tanpa keluar dari grup WhatsApp.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Sembunyikan dari Daftar", style: .default) { _ in
            ChatPreferences.shared.hideRoom(room)
        })
        alert.addAction(UIAlertAction(title: "Keluar Permanen", style: .destructive) { _ in
            ChatPreferences.shared.hideRoom(room)
            MatrixService.shared.session?.leaveRoom(room.roomId) { _ in }
        })
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(alert, animated: true)
    }
}

extension ChatListViewController: UITableViewDataSource, UITableViewDelegate {

    func numberOfSections(in tableView: UITableView) -> Int {
        return 2
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if section == 0 {
            return archivedRooms.isEmpty ? 0 : 1
        }
        return activeRooms.count
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        return indexPath.section == 0 ? 52 : 76
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if indexPath.section == 0 {
            guard let cell = tableView.dequeueReusableCell(withIdentifier: ArchivedEntryCell.reuseId, for: indexPath) as? ArchivedEntryCell else {
                return UITableViewCell()
            }
            cell.configure(count: archivedRooms.count)
            return cell
        }

        guard let cell = tableView.dequeueReusableCell(withIdentifier: ChatListCell.reuseId, for: indexPath) as? ChatListCell else {
            return UITableViewCell()
        }
        let room = activeRooms[indexPath.row]
        cell.configure(with: room, showPinBadge: true)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        if indexPath.section == 0 {
            let archivedVC = ArchivedChatsViewController()
            navigationController?.pushViewController(archivedVC, animated: true)
            return
        }

        let room = activeRooms[indexPath.row]
        if room.summary?.membership == .invite {
            promptAcceptInvite(for: room)
            return
        }
        let chatVC = ChatRoomViewController(room: room)
        navigationController?.pushViewController(chatVC, animated: true)
    }

    // Swipe kanan: Pin / Lepas Pin
    func tableView(_ tableView: UITableView, leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 1 else { return nil }
        let room = activeRooms[indexPath.row]
        let isPinned = ChatPreferences.shared.isPinned(room)

        let pinAction = UIContextualAction(style: .normal, title: isPinned ? "Lepas Pin" : "Pin") { _, _, done in
            ChatPreferences.shared.togglePin(room)
            done(true)
        }
        pinAction.backgroundColor = Theme.waTealGreen
        return UISwipeActionsConfiguration(actions: [pinAction])
    }

    // Swipe kiri: Arsipkan, Senyapkan, Hapus
    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 1 else { return nil }
        let room = activeRooms[indexPath.row]
        let isMuted = ChatPreferences.shared.isMuted(room)

        let archiveAction = UIContextualAction(style: .normal, title: "Arsip") { _, _, done in
            ChatPreferences.shared.setArchived(room, archived: true)
            done(true)
        }
        archiveAction.backgroundColor = UIColor(red: 52/255, green: 120/255, blue: 246/255, alpha: 1)

        let muteAction = UIContextualAction(style: .normal, title: isMuted ? "Bunyi" : "Senyap") { _, _, done in
            ChatPreferences.shared.toggleMute(room)
            done(true)
        }
        muteAction.backgroundColor = UIColor(red: 255/255, green: 149/255, blue: 0/255, alpha: 1)

        let deleteAction = UIContextualAction(style: .destructive, title: "Hapus") { [weak self] _, _, done in
            self?.confirmRemoveRoom(room)
            done(true)
        }

        let config = UISwipeActionsConfiguration(actions: [archiveAction, muteAction, deleteAction])
        config.performsFirstActionWithFullSwipe = false
        return config
    }

    private func promptAcceptInvite(for room: MXRoom) {
        let name = MatrixService.shared.displayName(for: room)
        let alert = UIAlertController(title: "Undangan Chat", message: "Terima undangan dari \(name)?", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Terima", style: .default) { [weak self] _ in
            MatrixService.shared.session?.joinRoom(room.roomId) { response in
                DispatchQueue.main.async {
                    if case .success(let joinedRoom) = response {
                        let chatVC = ChatRoomViewController(room: joinedRoom)
                        self?.navigationController?.pushViewController(chatVC, animated: true)
                    }
                }
            }
        })
        present(alert, animated: true)
    }
}

extension ChatListViewController: UISearchBarDelegate {
    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        reloadRooms()
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }
}

// MARK: - Halaman Chat Diarsipkan

final class ArchivedChatsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private var rooms: [MXRoom] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Diarsipkan"
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "", style: .plain, target: nil, action: nil)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 76
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 78, bottom: 0, right: 0)
        tableView.tableFooterView = UIView()
        tableView.register(ChatListCell.self, forCellReuseIdentifier: ChatListCell.reuseId)
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(reloadRooms), name: .matrixRoomsUpdated, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reloadRooms), name: .chatPreferencesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
        applyTheme()
        reloadRooms()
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
        tableView.backgroundColor = Theme.screenBackground
        tableView.separatorColor = Theme.separatorColor
        tableView.reloadData()
    }

    @objc private func reloadRooms() {
        rooms = MatrixService.shared.archivedChatRooms()
        tableView.reloadData()
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rooms.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ChatListCell.reuseId, for: indexPath) as? ChatListCell else {
            return UITableViewCell()
        }
        cell.configure(with: rooms[indexPath.row], showPinBadge: false)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let chatVC = ChatRoomViewController(room: rooms[indexPath.row])
        navigationController?.pushViewController(chatVC, animated: true)
    }

    func tableView(_ tableView: UITableView, trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        let room = rooms[indexPath.row]
        let isMuted = ChatPreferences.shared.isMuted(room)

        let unarchiveAction = UIContextualAction(style: .normal, title: "Keluarkan") { _, _, done in
            ChatPreferences.shared.setArchived(room, archived: false)
            done(true)
        }
        unarchiveAction.backgroundColor = Theme.waTealGreen

        let muteAction = UIContextualAction(style: .normal, title: isMuted ? "Bunyi" : "Senyap") { _, _, done in
            ChatPreferences.shared.toggleMute(room)
            done(true)
        }
        muteAction.backgroundColor = UIColor(red: 255/255, green: 149/255, blue: 0/255, alpha: 1)

        return UISwipeActionsConfiguration(actions: [unarchiveAction, muteAction])
    }
}

// MARK: - Cell Baris "Diarsipkan"

private final class ArchivedEntryCell: UITableViewCell {
    static let reuseId = "ArchivedEntryCell"

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        iconView.image = IconFactory.archiveBox(size: 20, color: Theme.waTealGreen)
        iconView.tintColor = Theme.waTealGreen
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.text = "Diarsipkan"
        titleLabel.font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
        titleLabel.textColor = Theme.primaryText
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        countLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        countLabel.textColor = Theme.waTealGreen
        countLabel.textAlignment = .right
        countLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(countLabel)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 26),
            iconView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 22),
            iconView.heightAnchor.constraint(equalToConstant: 22),

            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 78),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            countLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            countLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(count: Int) {
        backgroundColor = Theme.screenBackground
        titleLabel.textColor = Theme.primaryText
        countLabel.text = "\(count)"
    }
}

// MARK: - Cell Daftar Chat Modern ala WhatsApp

final class ChatListCell: UITableViewCell {
    static let reuseId = "ChatListCell"

    private let avatarView = UIView()
    private let avatarLabel = UILabel()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private var currentRoomId: String?
    private let timeLabel = UILabel()
    private let messageLabel = UILabel()
    private let iconsStack = UIStackView()
    private let pinIconView = UIImageView()
    private let muteIconView = UIImageView()
    private let badgeLabel = UnreadBadgeLabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        avatarView.layer.cornerRadius = 25
        avatarView.clipsToBounds = true
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        avatarLabel.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        avatarLabel.textColor = .white
        avatarLabel.textAlignment = .center
        avatarLabel.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarLabel)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarImageView)

        nameLabel.textColor = Theme.primaryText
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = UIFont.systemFont(ofSize: 12)
        timeLabel.textColor = Theme.secondaryText
        timeLabel.textAlignment = .right
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        messageLabel.textColor = Theme.secondaryText
        messageLabel.numberOfLines = 2
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        pinIconView.image = IconFactory.pin(size: 14, color: Theme.secondaryText)
        pinIconView.tintColor = Theme.secondaryText
        pinIconView.contentMode = .scaleAspectFit
        pinIconView.translatesAutoresizingMaskIntoConstraints = false
        pinIconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        pinIconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        muteIconView.image = IconFactory.muteBell(size: 14, color: Theme.secondaryText)
        muteIconView.tintColor = Theme.secondaryText
        muteIconView.contentMode = .scaleAspectFit
        muteIconView.translatesAutoresizingMaskIntoConstraints = false
        muteIconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        muteIconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        badgeLabel.backgroundColor = Theme.waAccentGreen
        badgeLabel.textColor = .white
        badgeLabel.font = UIFont.boldSystemFont(ofSize: 11.5)
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 10
        badgeLabel.clipsToBounds = true
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.heightAnchor.constraint(equalToConstant: 20).isActive = true

        iconsStack.axis = .horizontal
        iconsStack.spacing = 6
        iconsStack.alignment = .center
        iconsStack.translatesAutoresizingMaskIntoConstraints = false
        iconsStack.addArrangedSubview(muteIconView)
        iconsStack.addArrangedSubview(pinIconView)
        iconsStack.addArrangedSubview(badgeLabel)

        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(timeLabel)
        contentView.addSubview(messageLabel)
        contentView.addSubview(iconsStack)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 50),
            avatarView.heightAnchor.constraint(equalToConstant: 50),

            avatarLabel.centerXAnchor.constraint(equalTo: avatarView.centerXAnchor),
            avatarLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),

            avatarImageView.topAnchor.constraint(equalTo: avatarView.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarView.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor),

            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 14),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            messageLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            messageLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: iconsStack.leadingAnchor, constant: -8),
            messageLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),

            iconsStack.centerYAnchor.constraint(equalTo: messageLabel.centerYAnchor),
            iconsStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14)
        ])
    }

    func configure(with room: MXRoom, showPinBadge: Bool) {
        let scale = Theme.currentFontScale
        let prefs = ChatPreferences.shared
        let name = MatrixService.shared.displayName(for: room)

        backgroundColor = Theme.screenBackground
        nameLabel.textColor = Theme.primaryText
        messageLabel.textColor = Theme.secondaryText
        pinIconView.tintColor = Theme.secondaryText
        muteIconView.tintColor = Theme.secondaryText

        nameLabel.font = UIFont.systemFont(ofSize: scale.listTitleFontSize, weight: .semibold)
        messageLabel.font = UIFont.systemFont(ofSize: scale.listSubtitleFontSize)

        nameLabel.text = name
        currentRoomId = room.roomId
        avatarView.backgroundColor = Theme.avatarColor(for: room.roomId)
        avatarLabel.text = Theme.initials(from: name)

        if let cached = MatrixService.shared.cachedAvatar(for: room) {
            avatarImageView.image = cached
        } else {
            avatarImageView.image = nil
            let expectedRoomId = room.roomId
            MatrixService.shared.loadAvatar(for: room) { [weak self] img in
                guard let self = self, self.currentRoomId == expectedRoomId else { return }
                self.avatarImageView.image = img
            }
        }

        messageLabel.text = MatrixService.shared.lastMessagePreview(for: room)

        let ts = room.summary?.lastMessage?.originServerTs ?? 0
        timeLabel.text = Theme.formatChatListTimestamp(ts)

        let isMuted = prefs.isMuted(room)
        let isPinned = showPinBadge && prefs.isPinned(room)
        muteIconView.isHidden = !isMuted
        pinIconView.isHidden = !isPinned

        let unread = room.summary?.notificationCount ?? 0
        if unread > 0 {
            badgeLabel.isHidden = false
            badgeLabel.text = unread > 99 ? "99+" : "\(unread)"
            badgeLabel.backgroundColor = isMuted ? Theme.secondaryText : Theme.waAccentGreen
            timeLabel.textColor = isMuted ? Theme.secondaryText : Theme.waAccentGreen
        } else {
            badgeLabel.isHidden = true
            timeLabel.textColor = Theme.secondaryText
        }
    }
}

private final class UnreadBadgeLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let base = super.intrinsicContentSize
        let width = max(20, base.width + 10)
        return CGSize(width: width, height: 20)
    }
}
