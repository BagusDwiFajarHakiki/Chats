import UIKit
import MatrixSDK

final class ChatListViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let refreshControl = UIRefreshControl()
    private let searchContainerView = UIView()
    private let searchTextField = UITextField()
    private let verificationBanner = UIButton(type: .system)
    private let syncTitleLabel = UILabel()
    private var isSearchActive = false
    private var searchDebounceWorkItem: DispatchWorkItem?
    private var roomsReloadWorkItem: DispatchWorkItem?
    private var prefsUpdateWorkItem: DispatchWorkItem?

    private var activeRooms: [MXRoom] = []
    private var archivedRooms: [MXRoom] = []
    private var bannerHeightConstraint: NSLayoutConstraint?
    private var isVisible = false
    private var needsReloadWhenVisible = false
    private var isTableEditing = false
    private var lastAppliedThemeDark: Bool?

    override var prefersStatusBarHidden: Bool { return true }

    private let customStatusBar = CustomStatusBarView(title: "Chats")
    private var dockedKeyboard: CustomKeyboardView?
    private var highlightedRow = 0

    override func viewDidLoad() {
        super.viewDidLoad()
        setupNavigationBar()
        setupSearchBar()
        setupVerificationBanner()
        setupTableView()
        customStatusBar.isHidden = true
        customStatusBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(customStatusBar)
        NSLayoutConstraint.activate([
            customStatusBar.topAnchor.constraint(equalTo: view.topAnchor),
            customStatusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            customStatusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        setupDockedKeyboardIfNeeded()
        registerNotifications()
        applyTheme()
        reloadRooms()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        isVisible = true
        KeyboardShellViewController.shared?.setStatusBarTitle("Chats")
        KeyboardShellViewController.shared?.applyShellTheme()
        bindSharedKeyboard()
        MatrixService.shared.refreshCrossSigningState()
        if lastAppliedThemeDark != Theme.isDark {
            applyTheme()
        }
        if needsReloadWhenVisible || activeRooms.isEmpty {
            needsReloadWhenVisible = false
            applyRoomsUpdate(animated: !activeRooms.isEmpty)
        } else {
            updateSyncTitle()
            updateVerificationBanner()
        }
        restoreHighlightIfNeeded()
    }

    private func restoreHighlightIfNeeded() {
        guard !activeRooms.isEmpty else { return }
        highlightedRow = min(max(0, highlightedRow), activeRooms.count - 1)
        let ip = IndexPath(row: highlightedRow, section: 1)
        if tableView.numberOfSections > 1, ip.row < tableView.numberOfRows(inSection: 1) {
            tableView.selectRow(at: ip, animated: false, scrollPosition: .none)
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        if isSearchActive {
            searchTextField.resignFirstResponder()
        }
    }

    deinit {
        searchDebounceWorkItem?.cancel()
        roomsReloadWorkItem?.cancel()
        prefsUpdateWorkItem?.cancel()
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
        customStatusBar.applyTheme()
        dockedKeyboard?.applyTheme()
        applySearchFieldTheme()
        tableView.reloadData()
    }

    private func applySearchFieldTheme() {
        searchContainerView.backgroundColor = Theme.inputBackground
        searchTextField.textColor = Theme.primaryText
        searchTextField.keyboardAppearance = Theme.isDark ? .dark : .default
        searchTextField.attributedPlaceholder = NSAttributedString(
            string: "Cari chat...",
            attributes: [.foregroundColor: Theme.secondaryText]
        )
    }

    private func setupNavigationBar() {
        // Hilangkan teks "Chats" di tombol kembali saat masuk ke ruang chat
        navigationItem.backBarButtonItem = UIBarButtonItem(title: "", style: .plain, target: nil, action: nil)

        if isSearchActive {
            navigationItem.leftBarButtonItem = nil
            navigationItem.titleView = searchContainerView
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

        // Posisi kanan atas: ikon Cari rapat di sebelah kiri ikon Settings
        let searchBtn = UIButton(type: .system)
        searchBtn.setImage(IconFactory.search(size: 19, color: .white), for: .normal)
        searchBtn.tintColor = .white
        searchBtn.addTarget(self, action: #selector(openSearch), for: .touchUpInside)
        searchBtn.translatesAutoresizingMaskIntoConstraints = false
        searchBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true
        searchBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let gearBtn = UIButton(type: .system)
        gearBtn.setImage(IconFactory.gear(size: 21, color: .white), for: .normal)
        gearBtn.tintColor = .white
        gearBtn.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        gearBtn.translatesAutoresizingMaskIntoConstraints = false
        gearBtn.widthAnchor.constraint(equalToConstant: 30).isActive = true
        gearBtn.heightAnchor.constraint(equalToConstant: 34).isActive = true

        let actionsStack = UIStackView(arrangedSubviews: [searchBtn, gearBtn])
        actionsStack.axis = .horizontal
        actionsStack.spacing = 2
        actionsStack.alignment = .center
        navigationItem.rightBarButtonItems = [UIBarButtonItem(customView: actionsStack)]
    }

    private func setupSearchBar() {
        let width = max(200, UIScreen.main.bounds.width - 96)
        searchContainerView.frame = CGRect(x: 0, y: 0, width: width, height: 34)
        searchContainerView.layer.cornerRadius = 17
        searchContainerView.clipsToBounds = true

        let iconView = UIImageView(image: IconFactory.search(size: 15, color: Theme.secondaryText))
        iconView.tintColor = Theme.secondaryText
        iconView.contentMode = .scaleAspectFit
        iconView.translatesAutoresizingMaskIntoConstraints = false

        searchTextField.font = UIFont.systemFont(ofSize: 15)
        searchTextField.tintColor = Theme.waTealGreen
        searchTextField.clearButtonMode = .whileEditing
        searchTextField.returnKeyType = .search
        searchTextField.autocorrectionType = .no
        searchTextField.spellCheckingType = .no
        searchTextField.smartQuotesType = .no
        searchTextField.smartDashesType = .no
        searchTextField.smartInsertDeleteType = .no
        searchTextField.inputAssistantItem.leadingBarButtonGroups = []
        searchTextField.inputAssistantItem.trailingBarButtonGroups = []
        searchTextField.delegate = self
        searchTextField.addTarget(self, action: #selector(handleSearchTextChanged), for: .editingChanged)
        searchTextField.translatesAutoresizingMaskIntoConstraints = false

        searchContainerView.addSubview(iconView)
        searchContainerView.addSubview(searchTextField)
        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: searchContainerView.leadingAnchor, constant: 12),
            iconView.centerYAnchor.constraint(equalTo: searchContainerView.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            searchTextField.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            searchTextField.trailingAnchor.constraint(equalTo: searchContainerView.trailingAnchor, constant: -8),
            searchTextField.topAnchor.constraint(equalTo: searchContainerView.topAnchor),
            searchTextField.bottomAnchor.constraint(equalTo: searchContainerView.bottomAnchor)
        ])
        applySearchFieldTheme()
    }

    @objc private func openSearch() {
        isSearchActive = true
        searchContainerView.frame = CGRect(x: 0, y: 0, width: max(200, UIScreen.main.bounds.width - 96), height: 34)
        setupNavigationBar()
        updateSyncTitle()
        searchTextField.becomeFirstResponder()
    }

    @objc private func closeSearch() {
        searchDebounceWorkItem?.cancel()
        searchTextField.resignFirstResponder()
        searchTextField.text = ""
        isSearchActive = false
        setupNavigationBar()
        reloadRooms()
    }

    @objc private func handleSearchTextChanged() {
        searchDebounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.reloadRooms()
        }
        searchDebounceWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: item)
    }

    private func setupVerificationBanner() {
        verificationBanner.backgroundColor = Theme.warningBackground
        verificationBanner.setTitleColor(Theme.warningText, for: .normal)
        verificationBanner.titleLabel?.font = UIFont.boldSystemFont(ofSize: 12.5)
        verificationBanner.titleLabel?.numberOfLines = 2
        verificationBanner.titleLabel?.textAlignment = .center
        verificationBanner.setTitle("Perangkat belum diverifikasi — Ketuk untuk verifikasi emoji E2EE", for: .normal)
        verificationBanner.titleLabel?.font = UIFont.systemFont(ofSize: 13)
        // Setup emoji font untuk title
        if #available(iOS 13.0, *) {
            if let titleLabel = verificationBanner.titleLabel {
                let attrString = NSMutableAttributedString(string: verificationBanner.title(for: .normal) ?? "")
                attrString.addAttribute(NSAttributedString.Key.font, value: EmojiFixHelper.emojiFont(size: 13), range: NSRange(location: 0, length: attrString.length))
                verificationBanner.setAttributedTitle(attrString, for: .normal)
            }
        }
        verificationBanner.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        verificationBanner.addTarget(self, action: #selector(handleVerifyBannerTap), for: .touchUpInside)
        verificationBanner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(verificationBanner)

        let heightConstraint = verificationBanner.heightAnchor.constraint(equalToConstant: 0)
        bannerHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            verificationBanner.topAnchor.constraint(equalTo: view.topAnchor, constant: 24),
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

        refreshControl.tintColor = Theme.waTealGreen
        refreshControl.addTarget(self, action: #selector(handlePullToRefresh), for: .valueChanged)
        tableView.refreshControl = refreshControl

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

    private func setupDockedKeyboardIfNeeded() {
        // Menggunakan KeyboardShellViewController.shared tunggal (ala iPod) agar keyboard tetap diam saat transisi
        bindSharedKeyboard()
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
        kb.onReturn = { [weak self] in
            self?.openHighlightedChat()
        }
        kb.onShortcutBack = {}
        kb.onShortcutSettings = { [weak self] in
            guard let self = self else { return }
            self.navigationController?.setNavigationBarHidden(false, animated: false)
            self.navigationController?.pushViewController(SettingsViewController(), animated: true)
        }
        kb.onShortcutSelect = { [weak self] in
            self?.openHighlightedChat()
        }
        kb.onScrollUp = { [weak self] in
            self?.moveHighlight(delta: -1)
        }
        kb.onScrollDown = { [weak self] in
            self?.moveHighlight(delta: 1)
        }
    }

    private func moveHighlight(delta: Int) {
        guard !activeRooms.isEmpty else { return }
        highlightedRow = min(max(0, highlightedRow + delta), activeRooms.count - 1)
        let ip = IndexPath(row: highlightedRow, section: 1)
        if ip.row < tableView.numberOfRows(inSection: 1) {
            tableView.selectRow(at: ip, animated: true, scrollPosition: .middle)
        }
    }

    private func openHighlightedChat() {
        guard !activeRooms.isEmpty else { return }
        let idx = min(max(0, highlightedRow), activeRooms.count - 1)
        let vc = ChatRoomViewController(room: activeRooms[idx])
        navigationController?.pushViewController(vc, animated: true)
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(reloadRooms), name: .matrixRoomsUpdated, object: nil)
        nc.addObserver(self, selector: #selector(handleThemeUpdate), name: .themeDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleChatPreferencesChange), name: .chatPreferencesDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSessionStateChange), name: .matrixSessionStateChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleVerificationUpdate), name: .matrixVerificationUpdated, object: nil)
    }

    @objc private func handlePullToRefresh() {
        syncTitleLabel.text = "Menyinkronkan..."
        syncTitleLabel.sizeToFit()
        MatrixService.shared.triggerManualSync { [weak self] in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.refreshControl.endRefreshing()
                self.applyRoomsUpdate(animated: false)
            }
        }
    }

    @objc private func handleThemeUpdate() {
        applyTheme()
        applyRoomsUpdate(animated: false)
    }

    @objc private func handleChatPreferencesChange() {
        prefsUpdateWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.applyRoomsUpdate(animated: true)
        }
        prefsUpdateWorkItem = item
        // Reduce debounce dari 0.15s ke 0.05s
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: item)
    }

    @objc private func reloadRooms() {
        roomsReloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.applyRoomsUpdate(animated: false)
        }
        roomsReloadWorkItem = item
        // Reduce debounce dari 0.10s ke 0.03s untuk instant update
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: item)
    }

    private func applyRoomsUpdate(animated: Bool) {
        if (!isVisible || isTableEditing) && !activeRooms.isEmpty {
            needsReloadWhenVisible = true
            return
        }
        needsReloadWhenVisible = false
        let query = searchTextField.text ?? ""
        let newActive = MatrixService.shared.activeChatRooms(searchQuery: query)
        let newArchived = query.isEmpty ? MatrixService.shared.archivedChatRooms() : []

        let oldActiveIds = activeRooms.map { $0.roomId }
        let newActiveIds = newActive.map { $0.roomId }
        let oldHasArchive = !archivedRooms.isEmpty
        let newHasArchive = !newArchived.isEmpty

        let canAnimate = animated
            && tableView.window != nil
            && !refreshControl.isRefreshing
            && (!oldActiveIds.isEmpty || oldHasArchive)
            && Set(oldActiveIds).count == oldActiveIds.count
            && Set(newActiveIds).count == newActiveIds.count
            && tableView.numberOfRows(inSection: 0) == (oldHasArchive ? 1 : 0)
            && tableView.numberOfRows(inSection: 1) == oldActiveIds.count

        if !canAnimate {
            activeRooms = newActive
            archivedRooms = newArchived
            tableView.reloadData()
            updateSyncTitle()
            updateVerificationBanner()
            return
        }

        let oldIndexById = Dictionary(uniqueKeysWithValues: oldActiveIds.enumerated().map { ($1, $0) })
        let newIndexById = Dictionary(uniqueKeysWithValues: newActiveIds.enumerated().map { ($1, $0) })
        let oldSet = Set(oldActiveIds)
        let newSet = Set(newActiveIds)

        let deletedRows = oldActiveIds.enumerated()
            .filter { !newSet.contains($0.element) }
            .map { IndexPath(row: $0.offset, section: 1) }
        let insertedRows = newActiveIds.enumerated()
            .filter { !oldSet.contains($0.element) }
            .map { IndexPath(row: $0.offset, section: 1) }

        var moves: [(IndexPath, IndexPath)] = []
        for id in oldActiveIds where newSet.contains(id) {
            if let from = oldIndexById[id], let to = newIndexById[id], from != to {
                moves.append((IndexPath(row: from, section: 1), IndexPath(row: to, section: 1)))
            }
        }

        tableView.performBatchUpdates({
            self.activeRooms = newActive
            self.archivedRooms = newArchived

            if !oldHasArchive && newHasArchive {
                self.tableView.insertRows(at: [IndexPath(row: 0, section: 0)], with: .top)
            } else if oldHasArchive && !newHasArchive {
                self.tableView.deleteRows(at: [IndexPath(row: 0, section: 0)], with: .top)
            }

            if !deletedRows.isEmpty {
                self.tableView.deleteRows(at: deletedRows, with: .fade)
            }
            if !insertedRows.isEmpty {
                self.tableView.insertRows(at: insertedRows, with: .automatic)
            }
            for (from, to) in moves {
                self.tableView.moveRow(at: from, to: to)
            }
        }, completion: { _ in
            self.refreshVisibleCellsSmoothly()
        })

        updateSyncTitle()
        updateVerificationBanner()
    }

    private func refreshVisibleCellsSmoothly() {
        for indexPath in tableView.indexPathsForVisibleRows ?? [] {
            if indexPath.section == 0, let cell = tableView.cellForRow(at: indexPath) as? ArchivedEntryCell {
                cell.configure(count: archivedRooms.count)
            } else if indexPath.section == 1,
                      indexPath.row < activeRooms.count,
                      let cell = tableView.cellForRow(at: indexPath) as? ChatListCell {
                let room = activeRooms[indexPath.row]
                cell.configure(with: room, showPinBadge: true)
            }
        }
    }

    @objc private func handleSessionStateChange() {
        updateSyncTitle()
        updateVerificationBanner()
    }

    @objc private func handleVerificationUpdate() {
        updateVerificationBanner()
        guard let tx = MatrixService.shared.activeSASTransaction,
              tx.state != MXSASTransactionStateVerified,
              tx.state != MXSASTransactionStateCancelled,
              tx.state != MXSASTransactionStateCancelledByMe,
              tx.state != MXSASTransactionStateError else { return }
        let presenter = navigationController?.topViewController ?? self
        guard presenter.presentedViewController == nil, !(presenter is VerificationViewController) else { return }
        let vc = VerificationViewController()
        presenter.present(vc, animated: true)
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
        let presenter = navigationController?.topViewController ?? self
        guard presenter.presentedViewController == nil, !(presenter is VerificationViewController) else { return }
        if MatrixService.shared.activeSASTransaction != nil {
            presenter.present(VerificationViewController(), animated: true)
            return
        }
        MatrixService.shared.requestSelfVerification { [weak self] result in
            guard let self = self else { return }
            let target = self.navigationController?.topViewController ?? self
            switch result {
            case .success:
                guard target.presentedViewController == nil, !(target is VerificationViewController) else { return }
                let vc = VerificationViewController()
                target.present(vc, animated: true)
            case .failure(let error):
                if MatrixService.shared.activeSASTransaction != nil {
                    target.present(VerificationViewController(), animated: true)
                    return
                }
                let alert = UIAlertController(title: "Verifikasi", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                target.present(alert, animated: true)
            }
        }
    }

    @objc private func openSettings() {
        view.endEditing(true)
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

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === tableView, scrollView.isDragging || scrollView.isDecelerating else { return }
        guard !activeRooms.isEmpty, tableView.numberOfSections > 1 else { return }
        let probePoint = CGPoint(x: tableView.bounds.midX, y: scrollView.contentOffset.y + tableView.bounds.height * 0.5)
        if let ip = tableView.indexPathForRow(at: probePoint), ip.section == 1, ip.row != highlightedRow {
            highlightedRow = ip.row
            tableView.selectRow(at: ip, animated: false, scrollPosition: .none)
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        view.endEditing(true)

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

    func tableView(_ tableView: UITableView, willBeginEditingRowAt indexPath: IndexPath) {
        isTableEditing = true
    }

    func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
        isTableEditing = false
        if needsReloadWhenVisible && isVisible {
            needsReloadWhenVisible = false
            applyRoomsUpdate(animated: false)
        }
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

extension ChatListViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }
}

// MARK: - Halaman Chat Diarsipkan

final class ArchivedChatsViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {

    override var prefersStatusBarHidden: Bool { return true }

    private let customStatusBar = CustomStatusBarView(title: "Diarsipkan")
    private var highlightedRow = 0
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
        tableView.contentInsetAdjustmentBehavior = .never
        tableView.contentInset.top = 24
        tableView.scrollIndicatorInsets.top = 24
        view.addSubview(tableView)

        customStatusBar.isHidden = true
        customStatusBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(customStatusBar)

        NSLayoutConstraint.activate([
            customStatusBar.topAnchor.constraint(equalTo: view.topAnchor),
            customStatusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            customStatusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

        NotificationCenter.default.addObserver(self, selector: #selector(reloadRooms), name: .matrixRoomsUpdated, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleChatPreferencesChange), name: .chatPreferencesDidChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
        applyTheme()
        reloadRooms()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        KeyboardShellViewController.shared?.setStatusBarTitle("Diarsipkan")
        KeyboardShellViewController.shared?.applyShellTheme()
        tableView.contentOffset = CGPoint(x: 0, y: -24)
        bindSharedKeyboard()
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
        kb.onShortcutBack = { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
        kb.onShortcutSettings = { [weak self] in
            self?.navigationController?.pushViewController(SettingsViewController(), animated: true)
        }
        kb.onShortcutSelect = { [weak self] in
            self?.openHighlightedArchived()
        }
        kb.onReturn = { [weak self] in
            self?.openHighlightedArchived()
        }
        kb.onScrollUp = { [weak self] in
            self?.moveArchivedHighlight(delta: -1)
        }
        kb.onScrollDown = { [weak self] in
            self?.moveArchivedHighlight(delta: 1)
        }
    }

    private func moveArchivedHighlight(delta: Int) {
        guard !rooms.isEmpty else { return }
        highlightedRow = min(max(0, highlightedRow + delta), rooms.count - 1)
        let ip = IndexPath(row: highlightedRow, section: 0)
        if ip.row < tableView.numberOfRows(inSection: 0) {
            tableView.selectRow(at: ip, animated: true, scrollPosition: .middle)
        }
    }

    private func openHighlightedArchived() {
        guard !rooms.isEmpty else { return }
        let idx = min(max(0, highlightedRow), rooms.count - 1)
        navigationController?.pushViewController(ChatRoomViewController(room: rooms[idx]), animated: true)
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

    @objc private func handleChatPreferencesChange() {
        applyArchivedRoomsUpdate(animated: true)
    }

    @objc private func reloadRooms() {
        applyArchivedRoomsUpdate(animated: false)
    }

    private func applyArchivedRoomsUpdate(animated: Bool) {
        let newRooms = MatrixService.shared.archivedChatRooms()
        let oldIds = rooms.map { $0.roomId }
        let newIds = newRooms.map { $0.roomId }

        let canAnimate = animated
            && tableView.window != nil
            && !oldIds.isEmpty
            && Set(oldIds).count == oldIds.count
            && Set(newIds).count == newIds.count
            && tableView.numberOfRows(inSection: 0) == oldIds.count

        if !canAnimate {
            rooms = newRooms
            tableView.reloadData()
            return
        }

        let oldIndexById = Dictionary(uniqueKeysWithValues: oldIds.enumerated().map { ($1, $0) })
        let newIndexById = Dictionary(uniqueKeysWithValues: newIds.enumerated().map { ($1, $0) })
        let oldSet = Set(oldIds)
        let newSet = Set(newIds)

        let deletes = oldIds.enumerated().filter { !newSet.contains($0.element) }.map { IndexPath(row: $0.offset, section: 0) }
        let inserts = newIds.enumerated().filter { !oldSet.contains($0.element) }.map { IndexPath(row: $0.offset, section: 0) }
        var moves: [(IndexPath, IndexPath)] = []
        for id in oldIds where newSet.contains(id) {
            if let from = oldIndexById[id], let to = newIndexById[id], from != to {
                moves.append((IndexPath(row: from, section: 0), IndexPath(row: to, section: 0)))
            }
        }

        tableView.performBatchUpdates({
            self.rooms = newRooms
            if !deletes.isEmpty {
                self.tableView.deleteRows(at: deletes, with: .fade)
            }
            if !inserts.isEmpty {
                self.tableView.insertRows(at: inserts, with: .automatic)
            }
            for (from, to) in moves {
                self.tableView.moveRow(at: from, to: to)
            }
        }, completion: { _ in
            for ip in self.tableView.indexPathsForVisibleRows ?? [] where ip.row < self.rooms.count {
                if let cell = self.tableView.cellForRow(at: ip) as? ChatListCell {
                    UIView.transition(with: cell.contentView, duration: 0.2, options: [.transitionCrossDissolve]) {
                        cell.configure(with: self.rooms[ip.row], showPinBadge: false)
                    }
                }
            }
        })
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

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === tableView, scrollView.isDragging || scrollView.isDecelerating else { return }
        guard !rooms.isEmpty else { return }
        let probePoint = CGPoint(x: tableView.bounds.midX, y: scrollView.contentOffset.y + tableView.bounds.height * 0.5)
        if let ip = tableView.indexPathForRow(at: probePoint), ip.section == 0, ip.row != highlightedRow {
            highlightedRow = ip.row
            tableView.selectRow(at: ip, animated: false, scrollPosition: .none)
        }
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        view.endEditing(true)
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
    private let previewStack = UIStackView()
    private let statusIconView = UIImageView()
    private let mediaTypeIconView = UIImageView()
    private let messageLabel = UILabel()
    private let iconsStack = UIStackView()
    private let pinIconView = UIImageView()
    private let muteIconView = UIImageView()
    private let badgeLabel = UnreadBadgeLabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    override func setSelected(_ selected: Bool, animated: Bool) {
        let savedAvatarBg = avatarView.backgroundColor
        let savedBadgeBg = badgeLabel.backgroundColor
        super.setSelected(selected, animated: animated)
        avatarView.backgroundColor = savedAvatarBg
        badgeLabel.backgroundColor = savedBadgeBg
        let selView = UIView()
        selView.backgroundColor = Theme.isDark
            ? Theme.waTealGreen.withAlphaComponent(0.32)
            : Theme.waTealGreen.withAlphaComponent(0.14)
        selectedBackgroundView = selView
    }

    override func setHighlighted(_ highlighted: Bool, animated: Bool) {
        let savedAvatarBg = avatarView.backgroundColor
        let savedBadgeBg = badgeLabel.backgroundColor
        super.setHighlighted(highlighted, animated: animated)
        avatarView.backgroundColor = savedAvatarBg
        badgeLabel.backgroundColor = savedBadgeBg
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
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        timeLabel.font = UIFont.systemFont(ofSize: 12)
        timeLabel.textColor = Theme.secondaryText
        timeLabel.textAlignment = .right
        timeLabel.setContentHuggingPriority(.required, for: .horizontal)
        timeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        timeLabel.translatesAutoresizingMaskIntoConstraints = false

        statusIconView.contentMode = .scaleAspectFit
        statusIconView.isHidden = true
        statusIconView.setContentHuggingPriority(.required, for: .horizontal)
        statusIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusIconView.widthAnchor.constraint(equalToConstant: 16).isActive = true
        statusIconView.heightAnchor.constraint(equalToConstant: 12).isActive = true

        mediaTypeIconView.contentMode = .scaleAspectFit
        mediaTypeIconView.isHidden = true
        mediaTypeIconView.setContentHuggingPriority(.required, for: .horizontal)
        mediaTypeIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        mediaTypeIconView.translatesAutoresizingMaskIntoConstraints = false
        mediaTypeIconView.widthAnchor.constraint(equalToConstant: 14).isActive = true
        mediaTypeIconView.heightAnchor.constraint(equalToConstant: 14).isActive = true

        messageLabel.textColor = Theme.secondaryText
        messageLabel.numberOfLines = 1
        messageLabel.lineBreakMode = .byTruncatingTail
        messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        messageLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false

        previewStack.axis = .horizontal
        previewStack.spacing = 4
        previewStack.alignment = .center
        previewStack.distribution = .fill
        previewStack.translatesAutoresizingMaskIntoConstraints = false
        previewStack.addArrangedSubview(statusIconView)
        previewStack.addArrangedSubview(mediaTypeIconView)
        previewStack.addArrangedSubview(messageLabel)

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
        iconsStack.setContentHuggingPriority(.required, for: .horizontal)
        iconsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        iconsStack.translatesAutoresizingMaskIntoConstraints = false
        iconsStack.addArrangedSubview(muteIconView)
        iconsStack.addArrangedSubview(pinIconView)
        iconsStack.addArrangedSubview(badgeLabel)

        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(timeLabel)
        contentView.addSubview(previewStack)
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

            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 13),
            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 14),
            nameLabel.trailingAnchor.constraint(equalTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            previewStack.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 5),
            previewStack.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            previewStack.trailingAnchor.constraint(equalTo: iconsStack.leadingAnchor, constant: -8),
            previewStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -12),

            iconsStack.centerYAnchor.constraint(equalTo: previewStack.centerYAnchor),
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

        let isSameRoom = (currentRoomId == room.roomId)
        nameLabel.text = name
        currentRoomId = room.roomId
        avatarView.backgroundColor = Theme.avatarColor(for: room.roomId)
        avatarLabel.text = Theme.initials(from: name)

        if let cached = MatrixService.shared.cachedAvatar(for: room) {
            avatarImageView.image = cached
        } else {
            if !isSameRoom {
                avatarImageView.image = nil
            }
            let expectedRoomId = room.roomId
            MatrixService.shared.loadAvatar(for: room) { [weak self] img in
                guard let self = self, self.currentRoomId == expectedRoomId else { return }
                if let img = img {
                    self.avatarImageView.image = img
                }
            }
        }

        let lastInfo = MatrixService.shared.lastMessageInfo(for: room)
        if lastInfo.isOutgoing {
            switch lastInfo.sentState {
            case MXEventSentStateSent:
                statusIconView.isHidden = false
                let color = lastInfo.isReadByOther ? Theme.waReadBlue : Theme.secondaryText
                statusIconView.image = IconFactory.doubleCheck(width: 16, height: 12, color: color)
                statusIconView.tintColor = color
            case MXEventSentStateFailed:
                statusIconView.isHidden = false
                let warnColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
                statusIconView.image = IconFactory.warning(size: 13, color: warnColor)
                statusIconView.tintColor = warnColor
            default:
                statusIconView.isHidden = false
                statusIconView.image = IconFactory.singleCheck(size: 12, color: Theme.secondaryText)
                statusIconView.tintColor = Theme.secondaryText
            }
        } else {
            statusIconView.isHidden = true
        }

        let previewText = lastInfo.preview
        let checkSuffix = previewText.components(separatedBy: ": ").last ?? previewText
        if checkSuffix == "Foto" || checkSuffix == "GIF" {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.camera(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else if checkSuffix == "Video" {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.video(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else if checkSuffix == "Pesan suara" {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.mic(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else if checkSuffix == "Stiker" {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.stickerIcon(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else if checkSuffix.hasPrefix("Berkas") {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.paperclip(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else if previewText == "Pesan terenkripsi" {
            mediaTypeIconView.isHidden = false
            mediaTypeIconView.image = IconFactory.lock(size: 13, color: Theme.secondaryText)
            mediaTypeIconView.tintColor = Theme.secondaryText
        } else {
            mediaTypeIconView.isHidden = true
        }
        messageLabel.text = previewText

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
