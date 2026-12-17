import UIKit
import MatrixSDK

final class ChatListViewController: UIViewController {

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)
    private let verificationBanner = UIButton(type: .system)
    private let statusLabel = UILabel()

    private var rooms: [MXRoom] = []
    private var bannerHeightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        setupNavigationBar()
        setupSearchController()
        setupVerificationBanner()
        setupTableView()
        registerNotifications()
        reloadRooms()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadRooms()
        updateVerificationBanner()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupNavigationBar() {
        title = "Chats"
        let settingsButton = UIBarButtonItem(
            title: "Atur",
            style: .plain,
            target: self,
            action: #selector(openSettings)
        )
        let newChatButton = UIBarButtonItem(
            barButtonSystemItem: .compose,
            target: self,
            action: #selector(openNewWhatsAppChat)
        )
        navigationItem.rightBarButtonItems = [settingsButton, newChatButton]

        statusLabel.font = UIFont.systemFont(ofSize: 12)
        statusLabel.textColor = UIColor.white.withAlphaComponent(0.9)
        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: statusLabel)
    }

    private func setupSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Cari chat..."
        searchController.searchBar.tintColor = .white
        if let tf = searchController.searchBar.value(forKey: "searchField") as? UITextField {
            tf.backgroundColor = UIColor.white.withAlphaComponent(0.95)
            tf.textColor = Theme.primaryText
        }
        navigationItem.searchController = searchController
        definesPresentationContext = true
    }

    private func setupVerificationBanner() {
        verificationBanner.backgroundColor = Theme.warningBackground
        verificationBanner.setTitleColor(Theme.warningText, for: .normal)
        verificationBanner.titleLabel?.font = UIFont.boldSystemFont(ofSize: 12.5)
        verificationBanner.titleLabel?.numberOfLines = 2
        verificationBanner.titleLabel?.textAlignment = .center
        verificationBanner.setTitle("Perangkat belum diverifikasi (pesan terenkripsi bisa terkunci). Ketuk untuk verifikasi.", for: .normal)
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
        tableView.rowHeight = 74
        tableView.separatorColor = Theme.separatorColor
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 76, bottom: 0, right: 0)
        tableView.tableFooterView = UIView()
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
        nc.addObserver(self, selector: #selector(reloadRooms), name: .themeDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSessionStateChange), name: .matrixSessionStateChanged, object: nil)
        nc.addObserver(self, selector: #selector(handleVerificationUpdate), name: .matrixVerificationUpdated, object: nil)
    }

    @objc private func reloadRooms() {
        let query = searchController.searchBar.text ?? ""
        rooms = MatrixService.shared.filteredChatRooms(searchQuery: query)
        tableView.reloadData()
        updateStatusLabel()
        updateVerificationBanner()
    }

    @objc private func handleSessionStateChange() {
        updateStatusLabel()
        updateVerificationBanner()
    }

    @objc private func handleVerificationUpdate() {
        updateVerificationBanner()
        if MatrixService.shared.activeSASTransaction != nil && presentedViewController == nil {
            let vc = VerificationViewController()
            present(vc, animated: true)
        }
    }

    private func updateStatusLabel() {
        if MatrixService.shared.isSyncingInitialData {
            statusLabel.text = "Menyinkronkan..."
            statusLabel.sizeToFit()
            return
        }
        guard let session = MatrixService.shared.session else {
            statusLabel.text = ""
            return
        }
        switch session.state {
        case .syncInProgress, .backgroundSyncInProgress, .initialised, .storeDataReady:
            statusLabel.text = "Menyinkronkan..."
        case .homeserverNotReachable, .syncError, .initialSyncFailed:
            statusLabel.text = "Offline"
        case .running:
            statusLabel.text = "Terhubung"
        default:
            statusLabel.text = ""
        }
        statusLabel.sizeToFit()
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

    @objc private func openNewWhatsAppChat() {
        let alert = UIAlertController(
            title: "Chat WhatsApp Baru",
            message: "Masukkan nomor WhatsApp tujuan (contoh: 081234567890 atau +6281234567890). Aplikasi akan meminta bridge Beeper membuka chat tersebut.",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "+6281234567890"
            tf.keyboardType = .phonePad
        }
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Mulai Chat", style: .default) { [weak self] _ in
            guard let phone = alert.textFields?.first?.text, !phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return
            }
            self?.statusLabel.text = "Membuka chat..."
            self?.statusLabel.sizeToFit()
            MatrixService.shared.startWhatsAppChat(phoneNumber: phone) { result in
                self?.updateStatusLabel()
                switch result {
                case .success(let room):
                    let chatVC = ChatRoomViewController(room: room)
                    self?.navigationController?.pushViewController(chatVC, animated: true)
                case .failure(let error):
                    let errAlert = UIAlertController(title: "Gagal Membuka Chat", message: error.localizedDescription, preferredStyle: .alert)
                    errAlert.addAction(UIAlertAction(title: "OK", style: .default))
                    self?.present(errAlert, animated: true)
                }
            }
        })
        present(alert, animated: true)
    }
}

extension ChatListViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rooms.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ChatListCell.reuseId, for: indexPath) as? ChatListCell else {
            return UITableViewCell()
        }
        let room = rooms[indexPath.row]
        cell.configure(with: room)
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let room = rooms[indexPath.row]
        if room.summary?.membership == .invite {
            promptAcceptInvite(for: room)
            return
        }
        let chatVC = ChatRoomViewController(room: room)
        navigationController?.pushViewController(chatVC, animated: true)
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

extension ChatListViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        reloadRooms()
    }
}

// MARK: - Cell Daftar Chat ala WhatsApp

private final class ChatListCell: UITableViewCell {
    static let reuseId = "ChatListCell"

    private let avatarView = UIView()
    private let avatarLabel = UILabel()
    private let nameLabel = UILabel()
    private let timeLabel = UILabel()
    private let messageLabel = UILabel()
    private let badgeLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        avatarView.layer.cornerRadius = 24
        avatarView.clipsToBounds = true
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        avatarLabel.font = UIFont.boldSystemFont(ofSize: 17)
        avatarLabel.textColor = .white
        avatarLabel.textAlignment = .center
        avatarLabel.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarLabel)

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

        badgeLabel.backgroundColor = Theme.waAccentGreen
        badgeLabel.textColor = .white
        badgeLabel.font = UIFont.boldSystemFont(ofSize: 11.5)
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 10
        badgeLabel.clipsToBounds = true
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(timeLabel)
        contentView.addSubview(messageLabel)
        contentView.addSubview(badgeLabel)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 48),
            avatarView.heightAnchor.constraint(equalToConstant: 48),

            avatarLabel.centerXAnchor.constraint(equalTo: avatarView.centerXAnchor),
            avatarLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),

            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 12),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: timeLabel.leadingAnchor, constant: -8),

            timeLabel.centerYAnchor.constraint(equalTo: nameLabel.centerYAnchor),
            timeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            messageLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 4),
            messageLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: badgeLabel.leadingAnchor, constant: -8),
            messageLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),

            badgeLabel.centerYAnchor.constraint(equalTo: messageLabel.centerYAnchor),
            badgeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            badgeLabel.heightAnchor.constraint(equalToConstant: 20)
        ])
    }

    func configure(with room: MXRoom) {
        let scale = Theme.currentFontScale
        let name = MatrixService.shared.displayName(for: room)

        nameLabel.font = UIFont.systemFont(ofSize: scale.listTitleFontSize, weight: .semibold)
        messageLabel.font = UIFont.systemFont(ofSize: scale.listSubtitleFontSize)

        nameLabel.text = name
        avatarView.backgroundColor = Theme.avatarColor(for: room.roomId)
        avatarLabel.text = Theme.initials(from: name)

        messageLabel.text = MatrixService.shared.lastMessagePreview(for: room)

        let ts = room.summary?.lastMessage?.originServerTs ?? 0
        timeLabel.text = Theme.formatChatListTimestamp(ts)

        let unread = room.summary?.notificationCount ?? 0
        if unread > 0 {
            badgeLabel.isHidden = false
            badgeLabel.text = unread > 99 ? " 99+ " : " \(unread) "
            timeLabel.textColor = Theme.waAccentGreen
        } else {
            badgeLabel.isHidden = true
            timeLabel.textColor = Theme.secondaryText
        }
    }
}
