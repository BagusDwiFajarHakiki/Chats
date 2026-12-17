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
        tableView.rowHeight = 60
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
        let cell = tableView.dequeueReusableCell(withIdentifier: "ForwardCell")
            ?? UITableViewCell(style: .default, reuseIdentifier: "ForwardCell")
        let room = rooms[indexPath.row]
        cell.backgroundColor = Theme.screenBackground
        cell.textLabel?.text = MatrixService.shared.displayName(for: room)
        cell.textLabel?.font = UIFont.systemFont(ofSize: 16, weight: .medium)
        cell.textLabel?.textColor = Theme.primaryText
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

extension ForwardPickerViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        reloadRooms()
    }
}
