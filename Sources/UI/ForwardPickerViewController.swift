import UIKit
import MatrixSDK

final class ForwardPickerViewController: UIViewController {

    private let onSelectRoom: (MXRoom) -> Void
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let searchController = UISearchController(searchResultsController: nil)
    private var rooms: [MXRoom] = []

    init(onSelectRoom: @escaping (MXRoom) -> Void) {
        self.onSelectRoom = onSelectRoom
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Teruskan ke..."

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Batal",
            style: .plain,
            target: self,
            action: #selector(handleCancel)
        )

        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.searchBar.placeholder = "Cari kontak atau grup..."
        navigationItem.searchController = searchController
        definesPresentationContext = true

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 64
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 72, bottom: 0, right: 0)
        tableView.register(ForwardRoomCell.self, forCellReuseIdentifier: ForwardRoomCell.reuseId)
        tableView.tableFooterView = UIView()
        view.addSubview(tableView)

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])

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

    private func reloadRooms() {
        let q = searchController.searchBar.text ?? ""
        rooms = MatrixService.shared.activeChatRooms(searchQuery: q)
            + MatrixService.shared.archivedChatRooms(searchQuery: q)
        tableView.reloadData()
    }

    @objc private func handleCancel() {
        dismiss(animated: true)
    }
}

extension ForwardPickerViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return rooms.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ForwardRoomCell.reuseId, for: indexPath) as? ForwardRoomCell else {
            return UITableViewCell()
        }
        cell.configure(with: rooms[indexPath.row])
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let selected = rooms[indexPath.row]
        dismiss(animated: true) { [weak self] in
            self?.onSelectRoom(selected)
        }
    }
}

private final class ForwardRoomCell: UITableViewCell {
    static let reuseId = "ForwardRoomCell"

    private let avatarView = UIView()
    private let avatarLabel = UILabel()
    private let avatarImageView = UIImageView()
    private let nameLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var currentRoomId: String?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        avatarView.layer.cornerRadius = 22
        avatarView.clipsToBounds = true
        avatarView.translatesAutoresizingMaskIntoConstraints = false

        avatarLabel.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        avatarLabel.textColor = .white
        avatarLabel.textAlignment = .center
        avatarLabel.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarLabel)

        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarView.addSubview(avatarImageView)

        nameLabel.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
        nameLabel.numberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = UIFont.systemFont(ofSize: 13)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(avatarView)
        contentView.addSubview(nameLabel)
        contentView.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            avatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            avatarView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            avatarView.widthAnchor.constraint(equalToConstant: 44),
            avatarView.heightAnchor.constraint(equalToConstant: 44),

            avatarLabel.centerXAnchor.constraint(equalTo: avatarView.centerXAnchor),
            avatarLabel.centerYAnchor.constraint(equalTo: avatarView.centerYAnchor),

            avatarImageView.topAnchor.constraint(equalTo: avatarView.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarView.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarView.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarView.trailingAnchor),

            nameLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 11),
            nameLabel.leadingAnchor.constraint(equalTo: avatarView.trailingAnchor, constant: 14),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            subtitleLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 3),
            subtitleLabel.leadingAnchor.constraint(equalTo: nameLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14)
        ])
    }

    func configure(with room: MXRoom) {
        let name = MatrixService.shared.displayName(for: room)
        currentRoomId = room.roomId
        backgroundColor = Theme.screenBackground
        nameLabel.textColor = Theme.primaryText
        subtitleLabel.textColor = Theme.secondaryText

        nameLabel.text = name
        let kind = (room.summary?.isDirect ?? true) ? "Kontak" : "Grup"
        let info = MatrixService.shared.lastMessageInfo(for: room)
        subtitleLabel.text = info.preview.isEmpty ? kind : "\(kind) · \(info.preview)"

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
    }
}

extension ForwardPickerViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        reloadRooms()
    }
}
