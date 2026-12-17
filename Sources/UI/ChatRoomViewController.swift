import UIKit
import AVFoundation
import AVKit
import MobileCoreServices
import MatrixSDK

final class ChatRoomViewController: UIViewController {

    private let room: MXRoom
    private var liveTimeline: MXEventTimeline?
    private var timelineListener: Any?
    private var reactionListener: Any?
    private var editListener: Any?
    private var roomState: MXRoomState?

    private var events: [MXEvent] = []
    private var eventIds = Set<String>()
    private var replyTargetEvent: MXEvent?
    private var editTargetEvent: MXEvent?
    private var selectedEventForAction: MXEvent?
    private var isPaginating = false
    private var latestReadTimestamp: UInt64 = 0
    private var reloadWorkItem: DispatchWorkItem?

    // Audio playback & recording
    private var audioPlayer: AVAudioPlayer?
    private var playingEventId: String?
    private var audioRecorder: AVAudioRecorder?
    private var recordingFileURL: URL?
    private var recordingStartDate: Date?
    private var recordingTimer: Timer?

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let loadOlderButton = UIButton(type: .system)
    private let scrollToBottomButton = UIButton(type: .system)

    // Floating reaction bar saat pesan ditekan tahan
    private let reactionOverlay = UIView()
    private let reactionBackdropView = UIView()
    private let reactionBar = UIView()
    private var reactionBarTopConstraint: NSLayoutConstraint?

    private let contextBarView = UIView()
    private let contextLabel = UILabel()
    private let contextCloseButton = UIButton(type: .system)
    private var contextBarHeightConstraint: NSLayoutConstraint?

    private let recordingBarView = UIView()
    private let recordingLabel = UILabel()
    private let recordingCancelButton = UIButton(type: .system)
    private let recordingSendButton = UIButton(type: .system)
    private var recordingBarHeightConstraint: NSLayoutConstraint?

    private let composerContainer = UIView()
    private let composerPillView = UIView()
    private let attachButton = UIButton(type: .system)
    private let textView = UITextView()
    private let actionButton = UIButton(type: .system)
    private var composerBottomConstraint: NSLayoutConstraint?
    private var textViewHeightConstraint: NSLayoutConstraint?

    private let replyLocalizer = ReplyStringLocalizer()
    private static let quickReactions = ["👍", "❤️", "😂", "😮", "😢", "🙏"]

    init(room: MXRoom) {
        self.room = room
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let listener = timelineListener as? MXEventListener {
            liveTimeline?.remove(listener)
        }
        if let rListener = reactionListener {
            MatrixService.shared.session?.aggregations?.removeListener(rListener)
        }
        if let eListener = editListener {
            MatrixService.shared.session?.aggregations?.removeListener(eListener)
        }
        audioPlayer?.stop()
        audioRecorder?.stop()
        recordingTimer?.invalidate()
        reloadWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupNormalHeader()
        setupTableView()
        setupComposer()
        setupScrollToBottomButton()
        setupReactionOverlay()
        setupObservers()
        applyTheme()
        setupTimeline()
        setupAggregationListeners()
        updateActionButtonAppearance()

        room.markAllAsRead()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        audioPlayer?.stop()
        playingEventId = nil
        room.markAllAsRead()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.waChatBackground
        tableView.backgroundColor = Theme.waChatBackground
        composerContainer.backgroundColor = Theme.waChatBackground
        composerPillView.backgroundColor = Theme.cardBackground
        contextBarView.backgroundColor = Theme.cardBackground.withAlphaComponent(0.96)
        contextLabel.textColor = Theme.primaryText
        contextCloseButton.setTitleColor(Theme.secondaryText, for: .normal)
        recordingBarView.backgroundColor = Theme.recordingBarBackground
        recordingCancelButton.setTitleColor(Theme.secondaryText, for: .normal)
        reactionBar.backgroundColor = Theme.cardBackground
        textView.textColor = Theme.primaryText
        textView.keyboardAppearance = Theme.isDark ? .dark : .default
        attachButton.setImage(IconFactory.plus(size: 20, color: Theme.secondaryText), for: .normal)
        attachButton.tintColor = Theme.secondaryText
        scrollToBottomButton.backgroundColor = Theme.cardBackground
        scrollToBottomButton.setImage(IconFactory.arrowDown(size: 18, color: Theme.secondaryText), for: .normal)
        scrollToBottomButton.tintColor = Theme.secondaryText
        tableView.reloadData()
    }

    // MARK: - Header Normal & Contextual Action Bar ala WhatsApp

    private func setupNormalHeader() {
        selectedEventForAction = nil
        navigationItem.hidesBackButton = false
        navigationItem.titleView = nil
        navigationItem.leftItemsSupplementBackButton = true
        navigationItem.rightBarButtonItems = nil

        let name = MatrixService.shared.displayName(for: room)
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let avatar = UIView()
        avatar.backgroundColor = Theme.avatarColor(for: room.roomId)
        avatar.layer.cornerRadius = 17
        avatar.clipsToBounds = true
        avatar.translatesAutoresizingMaskIntoConstraints = false

        let initLbl = UILabel()
        initLbl.text = Theme.initials(from: name)
        initLbl.font = UIFont.systemFont(ofSize: 13, weight: .bold)
        initLbl.textColor = .white
        initLbl.textAlignment = .center
        initLbl.translatesAutoresizingMaskIntoConstraints = false
        avatar.addSubview(initLbl)

        let avatarImageView = UIImageView()
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatar.addSubview(avatarImageView)

        if let cached = MatrixService.shared.cachedAvatar(for: room) {
            avatarImageView.image = cached
        } else {
            MatrixService.shared.loadAvatar(for: room) { img in
                avatarImageView.image = img
            }
        }

        let nameLbl = UILabel()
        nameLbl.text = name
        nameLbl.font = UIFont.systemFont(ofSize: 16.5, weight: .semibold)
        nameLbl.textColor = .white
        nameLbl.textAlignment = .left
        nameLbl.lineBreakMode = .byTruncatingTail
        nameLbl.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(avatar)
        container.addSubview(nameLbl)

        let availableWidth = max(180, UIScreen.main.bounds.width - 76)
        NSLayoutConstraint.activate([
            avatar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            avatar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            initLbl.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            initLbl.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),

            avatarImageView.topAnchor.constraint(equalTo: avatar.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatar.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatar.trailingAnchor),

            nameLbl.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 10),
            nameLbl.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -8),
            nameLbl.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            container.heightAnchor.constraint(equalToConstant: 38),
            container.widthAnchor.constraint(equalToConstant: availableWidth)
        ])

        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: container)
    }

    private func enterContextualActionMode(for event: MXEvent, at indexPath: IndexPath) {
        selectedEventForAction = event
        let myId = MatrixService.shared.session?.myUserId
        let isOutgoing = (event.sender == myId)
        let msgType = event.content?["msgtype"] as? String

        navigationItem.hidesBackButton = true
        navigationItem.leftItemsSupplementBackButton = false
        navigationItem.titleView = nil
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "✕",
            style: .plain,
            target: self,
            action: #selector(exitContextualActionMode)
        )

        var actions: [UIBarButtonItem] = []

        let forwardBtn = UIBarButtonItem(
            image: IconFactory.forward(size: 20, color: .white),
            style: .plain,
            target: self,
            action: #selector(handleContextualForward)
        )
        actions.append(forwardBtn)

        if isOutgoing {
            let deleteBtn = UIBarButtonItem(
                image: IconFactory.trash(size: 20, color: .white),
                style: .plain,
                target: self,
                action: #selector(handleContextualDelete)
            )
            actions.append(deleteBtn)
        }

        if let body = event.content?["body"] as? String, !body.isEmpty {
            let copyBtn = UIBarButtonItem(
                image: IconFactory.copyIcon(size: 20, color: .white),
                style: .plain,
                target: self,
                action: #selector(handleContextualCopy)
            )
            actions.append(copyBtn)
        }

        if isOutgoing && (msgType == "m.text" || msgType == "m.notice") {
            let editBtn = UIBarButtonItem(
                image: IconFactory.editPencil(size: 20, color: .white),
                style: .plain,
                target: self,
                action: #selector(handleContextualEdit)
            )
            actions.append(editBtn)
        }

        let replyBtn = UIBarButtonItem(
            image: IconFactory.reply(size: 20, color: .white),
            style: .plain,
            target: self,
            action: #selector(handleContextualReply)
        )
        actions.append(replyBtn)

        navigationItem.rightBarButtonItems = actions
        showFloatingReactionBar(forCellAt: indexPath)
        tableView.reloadData()
    }

    @objc private func exitContextualActionMode() {
        selectedEventForAction = nil
        reactionOverlay.isHidden = true
        setupNormalHeader()
        tableView.reloadData()
    }

    @objc private func handleContextualReply() {
        guard let event = selectedEventForAction else { return }
        exitContextualActionMode()
        setReplyTarget(event)
    }

    @objc private func handleContextualCopy() {
        guard let event = selectedEventForAction else { return }
        if let body = event.content?["body"] as? String {
            UIPasteboard.general.string = body
        }
        exitContextualActionMode()
    }

    @objc private func handleContextualEdit() {
        guard let event = selectedEventForAction else { return }
        exitContextualActionMode()
        setEditTarget(event)
    }

    @objc private func handleContextualDelete() {
        guard let event = selectedEventForAction else { return }
        exitContextualActionMode()
        confirmDeleteMessage(event)
    }

    @objc private func handleContextualForward() {
        guard let event = selectedEventForAction else { return }
        exitContextualActionMode()
        let picker = ForwardPickerViewController { [weak self] targetRoom in
            MatrixService.shared.forward(event: event, to: targetRoom) { result in
                switch result {
                case .success:
                    let chatVC = ChatRoomViewController(room: targetRoom)
                    self?.navigationController?.pushViewController(chatVC, animated: true)
                case .failure(let error):
                    self?.showAlert(title: "Gagal Meneruskan", message: error.localizedDescription)
                }
            }
        }
        let nav = UINavigationController(rootViewController: picker)
        present(nav, animated: true)
    }

    private func setupReactionOverlay() {
        reactionOverlay.isHidden = true
        reactionOverlay.translatesAutoresizingMaskIntoConstraints = false

        reactionBackdropView.backgroundColor = UIColor.black.withAlphaComponent(0.08)
        reactionBackdropView.translatesAutoresizingMaskIntoConstraints = false
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(exitContextualActionMode))
        reactionBackdropView.addGestureRecognizer(dismissTap)
        reactionOverlay.addSubview(reactionBackdropView)

        reactionBar.backgroundColor = .white
        reactionBar.layer.cornerRadius = 24
        reactionBar.layer.shadowColor = UIColor.black.cgColor
        reactionBar.layer.shadowOpacity = 0.16
        reactionBar.layer.shadowOffset = CGSize(width: 0, height: 4)
        reactionBar.layer.shadowRadius = 10
        reactionBar.translatesAutoresizingMaskIntoConstraints = false

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.distribution = .fillEqually
        stack.translatesAutoresizingMaskIntoConstraints = false

        for emoji in Self.quickReactions {
            let btn = UIButton(type: .system)
            btn.setTitle(emoji, for: .normal)
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 24)
            btn.accessibilityLabel = emoji
            btn.addTarget(self, action: #selector(handleFloatingEmojiTap(_:)), for: .touchUpInside)
            stack.addArrangedSubview(btn)
        }

        reactionBar.addSubview(stack)
        reactionOverlay.addSubview(reactionBar)
        view.addSubview(reactionOverlay)

        let topConstraint = reactionBar.topAnchor.constraint(equalTo: reactionOverlay.topAnchor, constant: 20)
        reactionBarTopConstraint = topConstraint

        NSLayoutConstraint.activate([
            reactionOverlay.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            reactionOverlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            reactionOverlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            reactionOverlay.bottomAnchor.constraint(equalTo: composerContainer.topAnchor),

            reactionBackdropView.topAnchor.constraint(equalTo: reactionOverlay.topAnchor),
            reactionBackdropView.bottomAnchor.constraint(equalTo: reactionOverlay.bottomAnchor),
            reactionBackdropView.leadingAnchor.constraint(equalTo: reactionOverlay.leadingAnchor),
            reactionBackdropView.trailingAnchor.constraint(equalTo: reactionOverlay.trailingAnchor),

            stack.topAnchor.constraint(equalTo: reactionBar.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: reactionBar.bottomAnchor, constant: -6),
            stack.leadingAnchor.constraint(equalTo: reactionBar.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: reactionBar.trailingAnchor, constant: -12),
            topConstraint,
            reactionBar.heightAnchor.constraint(equalToConstant: 48),
            reactionBar.widthAnchor.constraint(equalToConstant: 268),
            reactionBar.centerXAnchor.constraint(equalTo: reactionOverlay.centerXAnchor)
        ])
    }

    private func showFloatingReactionBar(forCellAt indexPath: IndexPath) {
        let cellRect = tableView.rectForRow(at: indexPath)
        let rectInOverlay = tableView.convert(cellRect, to: reactionOverlay)
        let maxY = max(12, reactionOverlay.bounds.height - 64)
        let targetY = rectInOverlay.minY > 64 ? rectInOverlay.minY - 54 : min(rectInOverlay.maxY + 6, maxY)
        reactionBarTopConstraint?.constant = max(12, min(targetY, maxY))

        reactionOverlay.isHidden = false
        view.bringSubviewToFront(reactionOverlay)
    }

    @objc private func handleFloatingEmojiTap(_ sender: UIButton) {
        guard let emoji = sender.accessibilityLabel,
              let event = selectedEventForAction else { return }
        toggleReaction(emoji, on: event)
        exitContextualActionMode()
    }

    // MARK: - TableView & Modern Composer

    private func setupTableView() {
        loadOlderButton.setTitle("Muat pesan sebelumnya", for: .normal)
        loadOlderButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        loadOlderButton.setTitleColor(Theme.waTealGreen, for: .normal)
        loadOlderButton.frame = CGRect(x: 0, y: 0, width: 320, height: 38)
        loadOlderButton.addTarget(self, action: #selector(handleLoadOlder), for: .touchUpInside)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = Theme.waChatBackground
        tableView.separatorStyle = .none
        tableView.alwaysBounceVertical = true
        tableView.keyboardDismissMode = .interactive
        tableView.dataSource = self
        tableView.delegate = self
        tableView.estimatedRowHeight = 80
        tableView.rowHeight = UITableView.automaticDimension
        tableView.tableHeaderView = loadOlderButton
        tableView.register(MessageBubbleCell.self, forCellReuseIdentifier: MessageBubbleCell.reuseId)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(handleChatAreaTap))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        tableView.addGestureRecognizer(dismissTap)

        view.addSubview(tableView)
    }

    @objc private func handleChatAreaTap() {
        if textView.isFirstResponder {
            view.endEditing(true)
        }
    }

    private func setupComposer() {
        contextBarView.backgroundColor = UIColor.white.withAlphaComponent(0.96)
        contextBarView.clipsToBounds = true
        contextBarView.translatesAutoresizingMaskIntoConstraints = false

        let accentStrip = UIView()
        accentStrip.backgroundColor = Theme.waTealGreen
        accentStrip.translatesAutoresizingMaskIntoConstraints = false

        contextLabel.font = UIFont.systemFont(ofSize: 12.5)
        contextLabel.textColor = Theme.primaryText
        contextLabel.numberOfLines = 2
        contextLabel.translatesAutoresizingMaskIntoConstraints = false

        contextCloseButton.setTitle("✕", for: .normal)
        contextCloseButton.setTitleColor(Theme.secondaryText, for: .normal)
        contextCloseButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 16)
        contextCloseButton.addTarget(self, action: #selector(clearContextTarget), for: .touchUpInside)
        contextCloseButton.translatesAutoresizingMaskIntoConstraints = false

        contextBarView.addSubview(accentStrip)
        contextBarView.addSubview(contextLabel)
        contextBarView.addSubview(contextCloseButton)

        recordingBarView.backgroundColor = UIColor(red: 255/255, green: 242/255, blue: 242/255, alpha: 1)
        recordingBarView.clipsToBounds = true
        recordingBarView.translatesAutoresizingMaskIntoConstraints = false

        recordingLabel.font = UIFont.boldSystemFont(ofSize: 13)
        recordingLabel.textColor = UIColor(red: 198/255, green: 40/255, blue: 40/255, alpha: 1)
        recordingLabel.translatesAutoresizingMaskIntoConstraints = false

        recordingCancelButton.setTitle("Batal", for: .normal)
        recordingCancelButton.setTitleColor(Theme.secondaryText, for: .normal)
        recordingCancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 14)
        recordingCancelButton.addTarget(self, action: #selector(cancelRecording), for: .touchUpInside)
        recordingCancelButton.translatesAutoresizingMaskIntoConstraints = false

        recordingSendButton.setTitle("Kirim VN", for: .normal)
        recordingSendButton.setTitleColor(.white, for: .normal)
        recordingSendButton.backgroundColor = Theme.waAccentGreen
        recordingSendButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 13)
        recordingSendButton.layer.cornerRadius = 14
        recordingSendButton.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        recordingSendButton.addTarget(self, action: #selector(stopAndSendRecording), for: .touchUpInside)
        recordingSendButton.translatesAutoresizingMaskIntoConstraints = false

        recordingBarView.addSubview(recordingLabel)
        recordingBarView.addSubview(recordingCancelButton)
        recordingBarView.addSubview(recordingSendButton)

        composerContainer.backgroundColor = Theme.waChatBackground
        composerContainer.translatesAutoresizingMaskIntoConstraints = false

        composerPillView.backgroundColor = .white
        composerPillView.layer.cornerRadius = 21
        composerPillView.layer.shadowColor = UIColor.black.cgColor
        composerPillView.layer.shadowOpacity = 0.06
        composerPillView.layer.shadowOffset = CGSize(width: 0, height: 1)
        composerPillView.layer.shadowRadius = 2
        composerPillView.translatesAutoresizingMaskIntoConstraints = false

        attachButton.setImage(IconFactory.plus(size: 20, color: Theme.secondaryText), for: .normal)
        attachButton.tintColor = Theme.secondaryText
        attachButton.addTarget(self, action: #selector(handleAttach), for: .touchUpInside)
        attachButton.translatesAutoresizingMaskIntoConstraints = false

        textView.font = UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize)
        textView.textColor = Theme.primaryText
        textView.backgroundColor = .clear
        textView.textContainerInset = UIEdgeInsets(top: 9, left: 4, bottom: 9, right: 6)
        textView.isScrollEnabled = false
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false

        actionButton.backgroundColor = Theme.waTealGreen
        actionButton.tintColor = .white
        actionButton.layer.cornerRadius = 20
        actionButton.addTarget(self, action: #selector(handleActionButtonTap), for: .touchUpInside)
        actionButton.translatesAutoresizingMaskIntoConstraints = false

        composerPillView.addSubview(attachButton)
        composerPillView.addSubview(textView)
        composerContainer.addSubview(composerPillView)
        composerContainer.addSubview(actionButton)

        view.addSubview(contextBarView)
        view.addSubview(recordingBarView)
        view.addSubview(composerContainer)

        let ctxHeight = contextBarView.heightAnchor.constraint(equalToConstant: 0)
        contextBarHeightConstraint = ctxHeight

        let recHeight = recordingBarView.heightAnchor.constraint(equalToConstant: 0)
        recordingBarHeightConstraint = recHeight

        let bottomConstraint = composerContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        composerBottomConstraint = bottomConstraint

        let tvHeight = textView.heightAnchor.constraint(equalToConstant: 40)
        textViewHeightConstraint = tvHeight

        NSLayoutConstraint.activate([
            tableView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: contextBarView.topAnchor),

            contextBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            contextBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            contextBarView.bottomAnchor.constraint(equalTo: recordingBarView.topAnchor),
            ctxHeight,

            accentStrip.leadingAnchor.constraint(equalTo: contextBarView.leadingAnchor, constant: 10),
            accentStrip.topAnchor.constraint(equalTo: contextBarView.topAnchor, constant: 6),
            accentStrip.bottomAnchor.constraint(equalTo: contextBarView.bottomAnchor, constant: -6),
            accentStrip.widthAnchor.constraint(equalToConstant: 4),

            contextLabel.leadingAnchor.constraint(equalTo: accentStrip.trailingAnchor, constant: 8),
            contextLabel.centerYAnchor.constraint(equalTo: contextBarView.centerYAnchor),
            contextLabel.trailingAnchor.constraint(equalTo: contextCloseButton.leadingAnchor, constant: -8),

            contextCloseButton.trailingAnchor.constraint(equalTo: contextBarView.trailingAnchor, constant: -8),
            contextCloseButton.centerYAnchor.constraint(equalTo: contextBarView.centerYAnchor),
            contextCloseButton.widthAnchor.constraint(equalToConstant: 32),

            recordingBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            recordingBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            recordingBarView.bottomAnchor.constraint(equalTo: composerContainer.topAnchor),
            recHeight,

            recordingLabel.leadingAnchor.constraint(equalTo: recordingBarView.leadingAnchor, constant: 14),
            recordingLabel.centerYAnchor.constraint(equalTo: recordingBarView.centerYAnchor),
            recordingLabel.trailingAnchor.constraint(lessThanOrEqualTo: recordingCancelButton.leadingAnchor, constant: -8),

            recordingCancelButton.trailingAnchor.constraint(equalTo: recordingSendButton.leadingAnchor, constant: -10),
            recordingCancelButton.centerYAnchor.constraint(equalTo: recordingBarView.centerYAnchor),

            recordingSendButton.trailingAnchor.constraint(equalTo: recordingBarView.trailingAnchor, constant: -12),
            recordingSendButton.centerYAnchor.constraint(equalTo: recordingBarView.centerYAnchor),
            recordingSendButton.heightAnchor.constraint(equalToConstant: 28),

            composerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            composerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomConstraint,

            composerPillView.topAnchor.constraint(equalTo: composerContainer.topAnchor, constant: 6),
            composerPillView.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -8),
            composerPillView.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: 8),
            composerPillView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -8),

            attachButton.leadingAnchor.constraint(equalTo: composerPillView.leadingAnchor, constant: 10),
            attachButton.bottomAnchor.constraint(equalTo: composerPillView.bottomAnchor, constant: -6),
            attachButton.widthAnchor.constraint(equalToConstant: 30),
            attachButton.heightAnchor.constraint(equalToConstant: 30),

            textView.topAnchor.constraint(equalTo: composerPillView.topAnchor, constant: 1),
            textView.bottomAnchor.constraint(equalTo: composerPillView.bottomAnchor, constant: -1),
            textView.leadingAnchor.constraint(equalTo: attachButton.trailingAnchor, constant: 2),
            textView.trailingAnchor.constraint(equalTo: composerPillView.trailingAnchor, constant: -8),
            tvHeight,

            actionButton.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -8),
            actionButton.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -8),
            actionButton.widthAnchor.constraint(equalToConstant: 40),
            actionButton.heightAnchor.constraint(equalToConstant: 40)
        ])
    }

    private func setupScrollToBottomButton() {
        scrollToBottomButton.setImage(IconFactory.arrowDown(size: 18, color: Theme.secondaryText), for: .normal)
        scrollToBottomButton.tintColor = Theme.secondaryText
        scrollToBottomButton.backgroundColor = Theme.cardBackground
        scrollToBottomButton.layer.cornerRadius = 19
        scrollToBottomButton.layer.shadowColor = UIColor.black.cgColor
        scrollToBottomButton.layer.shadowOpacity = 0.16
        scrollToBottomButton.layer.shadowOffset = CGSize(width: 0, height: 2)
        scrollToBottomButton.layer.shadowRadius = 4
        scrollToBottomButton.alpha = 0
        scrollToBottomButton.isHidden = true
        scrollToBottomButton.addTarget(self, action: #selector(handleScrollToBottomTap), for: .touchUpInside)
        scrollToBottomButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollToBottomButton)

        NSLayoutConstraint.activate([
            scrollToBottomButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            scrollToBottomButton.bottomAnchor.constraint(equalTo: contextBarView.topAnchor, constant: -12),
            scrollToBottomButton.widthAnchor.constraint(equalToConstant: 38),
            scrollToBottomButton.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    @objc private func handleScrollToBottomTap() {
        scrollToBottom(animated: true)
    }

    private func updateActionButtonAppearance() {
        let hasText = !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let icon = hasText ? IconFactory.send(size: 20, color: .white) : IconFactory.mic(size: 20, color: .white)
        actionButton.setImage(icon, for: .normal)
    }

    private func setupObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleEventsUpdated), name: NSNotification.Name.mxEventDidChangeSentState, object: nil)
        nc.addObserver(self, selector: #selector(handleEventsUpdated), name: NSNotification.Name.mxEventDidDecrypt, object: nil)
        nc.addObserver(self, selector: #selector(handleSessionSync), name: NSNotification.Name.mxSessionDidSync, object: nil)
        nc.addObserver(self, selector: #selector(handleKeysRestored), name: .matrixKeysRestored, object: nil)
        nc.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
    }

    @objc private func handleSessionSync() {
        refreshReadReceipts()
    }

    private func scheduleTableReload() {
        reloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.tableView.reloadData()
        }
        reloadWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    @objc private func handleKeyboard(_ note: Notification) {
        guard let info = note.userInfo,
              let frame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue,
              let duration = info[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval else {
            return
        }

        let isShowing = note.name == UIResponder.keyboardWillShowNotification
        let safeBottom = view.safeAreaInsets.bottom
        composerBottomConstraint?.constant = isShowing ? -(frame.height - safeBottom) : 0

        UIView.animate(withDuration: duration) {
            self.view.layoutIfNeeded()
        }
        if isShowing {
            scrollToBottom(animated: true)
        }
    }

    @objc private func handleEventsUpdated() {
        DispatchQueue.main.async { [weak self] in
            self?.scheduleTableReload()
        }
    }

    @objc private func handleKeysRestored() {
        DispatchQueue.main.async { [weak self] in
            self?.reloadTimelineFromStart()
        }
    }

    // MARK: - Matrix Timeline & Aggregations

    private func reloadTimelineFromStart() {
        events.removeAll()
        eventIds.removeAll()
        if let listener = timelineListener as? MXEventListener {
            liveTimeline?.remove(listener)
        }
        timelineListener = nil
        setupTimeline()
    }

    private func setupTimeline() {
        // Muat dulu pesan yang sudah tersimpan di store lokal agar langsung tampil
        if let enumerator = room.enumeratorForStoredMessages {
            var scanned = 0
            while scanned < 200 && events.count < 40, let event = enumerator.nextEvent {
                appendInitialStoredEvent(event)
                scanned += 1
            }
        }

        // Muat juga pesan outgoing yang masih tertunda / gagal agar tetap terlihat
        for event in (room.outgoingMessages() ?? []) {
            appendInitialStoredEvent(event)
        }

        if !events.isEmpty {
            events.sort { $0.originServerTs < $1.originServerTs }
            tableView.reloadData()
            scrollToBottom(animated: false)
        }

        room.liveTimeline { [weak self] timeline in
            guard let self = self, let timeline = timeline else { return }
            self.liveTimeline = timeline
            self.roomState = timeline.state
            timeline.resetPagination()

            self.timelineListener = timeline.listenToEvents([.roomMessage, .roomEncrypted, .roomRedaction]) { [weak self] event, direction, state in
                DispatchQueue.main.async {
                    self?.handleTimelineEvent(event, direction: direction, state: state)
                }
            }

            self.paginateBackwards(count: 35, scrollToBottomOnFinish: self.events.isEmpty)
        }
    }

    private func appendInitialStoredEvent(_ event: MXEvent) {
        if event.isEdit() {
            applyEditReplacement(event)
            return
        }
        guard isDisplayableMessage(event) else { return }
        if let id = event.eventId, !eventIds.contains(id) {
            eventIds.insert(id)
            events.append(event)
        }
    }

    private func setupAggregationListeners() {
        guard let aggregations = MatrixService.shared.session?.aggregations else { return }

        reactionListener = aggregations.listenToReactionCountUpdate(inRoom: room.roomId) { [weak self] _ in
            DispatchQueue.main.async {
                self?.scheduleTableReload()
            }
        }

        editListener = aggregations.listenToEditsUpdate(inRoom: room.roomId) { [weak self] replaceEvent in
            DispatchQueue.main.async {
                self?.applyEditReplacement(replaceEvent)
            }
        }
    }

    private func applyEditReplacement(_ replaceEvent: MXEvent) {
        if let targetId = replaceEvent.relatesTo?.eventId,
           let idx = events.firstIndex(where: { $0.eventId == targetId }) {
            if let edited = events[idx].editedEvent(fromReplacementEvent: replaceEvent) {
                events[idx] = edited
            }
            tableView.reloadData()
        } else {
            tableView.reloadData()
        }
    }

    private func handleTimelineEvent(_ event: MXEvent, direction: MXTimelineDirection, state: MXRoomState?) {
        if let state = state {
            roomState = state
        }

        if event.eventType == .roomRedaction {
            if let redactedId = event.redacts, let idx = events.firstIndex(where: { $0.eventId == redactedId }) {
                events[idx].redactedBecause = event.jsonDictionary()
                tableView.reloadData()
            }
            return
        }

        if event.isEdit() {
            applyEditReplacement(event)
            return
        }

        guard isDisplayableMessage(event) else { return }

        let incomingTxId = event.unsignedData?.transactionId
        if let existingIdx = events.firstIndex(where: {
            $0 === event ||
            (event.eventId != nil && $0.eventId == event.eventId) ||
            (incomingTxId != nil && $0.eventId == incomingTxId)
        }) {
            events[existingIdx] = event
            if let id = event.eventId {
                eventIds.insert(id)
            }
            tableView.reloadData()
            return
        }

        if let id = event.eventId {
            eventIds.insert(id)
        }

        if direction == .backwards {
            events.insert(event, at: 0)
        } else {
            events.append(event)
            room.markAllAsRead()
        }

        events.sort { $0.originServerTs < $1.originServerTs }
        tableView.reloadData()

        if direction == .forwards && !isPaginating {
            refreshReadReceipts()
            scrollToBottom(animated: true)
        }
    }

    private func isDisplayableMessage(_ event: MXEvent) -> Bool {
        // Terima baik roomMessage maupun roomEncrypted (termasuk yang masih menunggu dekripsi)
        return event.eventType == .roomMessage || event.eventType == .roomEncrypted
    }

    @objc private func handleLoadOlder() {
        paginateBackwards(count: 35, scrollToBottomOnFinish: false)
    }

    private func paginateBackwards(count: UInt, scrollToBottomOnFinish: Bool) {
        guard !isPaginating, let timeline = liveTimeline else { return }
        guard timeline.canPaginate(.backwards) else {
            loadOlderButton.setTitle("Awal obrolan", for: .normal)
            loadOlderButton.isEnabled = false
            return
        }

        isPaginating = true
        loadOlderButton.setTitle("Memuat...", for: .normal)
        let previousHeight = tableView.contentSize.height

        timeline.paginate(count, direction: .backwards, onlyFromStore: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isPaginating = false
                let canMore = timeline.canPaginate(.backwards)
                self.loadOlderButton.setTitle(canMore ? "Muat pesan sebelumnya" : "Awal obrolan", for: .normal)
                self.loadOlderButton.isEnabled = canMore
                self.tableView.reloadData()
                self.refreshReadReceipts()
                if scrollToBottomOnFinish {
                    self.scrollToBottom(animated: false)
                } else {
                    self.tableView.layoutIfNeeded()
                    let newHeight = self.tableView.contentSize.height
                    let delta = newHeight - previousHeight
                    if delta > 0 {
                        self.tableView.contentOffset.y += delta
                    }
                }
            }
        }
    }

    private func refreshReadReceipts() {
        let recent = events.suffix(12)
        for event in recent {
            guard let eventId = event.eventId else { continue }
            room.getEventReceipts(eventId, sorted: false) { [weak self] receipts in
                guard let self = self, !receipts.isEmpty else { return }
                if event.originServerTs > self.latestReadTimestamp {
                    self.latestReadTimestamp = event.originServerTs
                    DispatchQueue.main.async {
                        self.scheduleTableReload()
                    }
                }
            }
        }
    }

    private func scrollToBottom(animated: Bool) {
        guard !events.isEmpty else { return }
        let lastRow = events.count - 1
        let indexPath = IndexPath(row: lastRow, section: 0)
        DispatchQueue.main.async { [weak self] in
            guard let self = self, lastRow < self.tableView.numberOfRows(inSection: 0) else { return }
            self.tableView.scrollToRow(at: indexPath, at: .bottom, animated: animated)
        }
    }

    // MARK: - Actions (Kirim Teks, Edit, Balas, Voice Note, Foto/Video)

    @objc private func handleActionButtonTap() {
        let trimmed = (textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            sendOrCommitText(trimmed)
        } else {
            startVoiceRecording()
        }
    }

    private func sendOrCommitText(_ trimmed: String) {
        textView.text = ""
        updateTextViewHeight()
        updateActionButtonAppearance()

        if let editTarget = editTargetEvent {
            clearContextTarget()
            _ = MatrixService.shared.session?.aggregations?.replaceTextMessageEvent(
                editTarget,
                withTextMessage: trimmed,
                formattedText: nil,
                localEcho: nil,
                success: { [weak self] _ in
                    DispatchQueue.main.async {
                        self?.tableView.reloadData()
                    }
                },
                failure: { [weak self] error in
                    DispatchQueue.main.async {
                        self?.showAlert(title: "Gagal Edit", message: error.localizedDescription)
                    }
                }
            )
            return
        }

        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)

        var localEcho: MXEvent?
        if let target = replyTargetEvent {
            clearContextTarget()
            room.sendReply(
                to: target,
                textMessage: trimmed,
                formattedTextMessage: nil,
                stringLocalizer: replyLocalizer,
                threadId: nil,
                localEcho: &localEcho
            ) { [weak self] response in
                self?.handleSendCompletion(localEcho: localEcho, response: response)
            }
        } else {
            room.sendTextMessage(trimmed, formattedText: nil, threadId: nil, localEcho: &localEcho) { [weak self] response in
                self?.handleSendCompletion(localEcho: localEcho, response: response)
            }
        }
        appendLocalEcho(localEcho)
    }

    private func appendLocalEcho(_ event: MXEvent?) {
        guard let event = event else { return }
        if !events.contains(where: { $0 === event || (event.eventId != nil && $0.eventId == event.eventId) }) {
            if let id = event.eventId {
                eventIds.insert(id)
            }
            events.append(event)
            events.sort { $0.originServerTs < $1.originServerTs }
            tableView.reloadData()
            scrollToBottom(animated: true)
        }
    }

    private func handleSendCompletion(localEcho: MXEvent?, response: MXResponse<String?>) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let newId = localEcho?.eventId {
                self.eventIds.insert(newId)
            }
            self.tableView.reloadData()
            switch response {
            case .success:
                NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
            case .failure(let error):
                self.showAlert(title: "Pesan Gagal Terkirim", message: error.localizedDescription)
            }
        }
    }

    @objc private func clearContextTarget() {
        replyTargetEvent = nil
        editTargetEvent = nil
        contextBarHeightConstraint?.constant = 0
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }
    }

    private func setReplyTarget(_ event: MXEvent) {
        editTargetEvent = nil
        replyTargetEvent = event
        let senderName = displaySenderName(for: event.sender)
        let body = (event.content?["body"] as? String) ?? "Pesan"
        contextLabel.text = "Balas \(senderName): \(body)"
        contextBarHeightConstraint?.constant = 48
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }
        textView.becomeFirstResponder()
    }

    private func setEditTarget(_ event: MXEvent) {
        replyTargetEvent = nil
        editTargetEvent = event
        let body = (event.content?["body"] as? String) ?? ""
        contextLabel.text = "Mengedit pesan"
        contextBarHeightConstraint?.constant = 44
        textView.text = body
        updateTextViewHeight()
        updateActionButtonAppearance()
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }
        textView.becomeFirstResponder()
    }

    // MARK: - Rekam & Putar Voice Note

    private func startVoiceRecording() {
        let audioSession = AVAudioSession.sharedInstance()
        audioSession.requestRecordPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard granted else {
                    self?.showAlert(title: "Izin Mikrofon", message: "Aktifkan izin mikrofon di Pengaturan iPhone untuk merekam pesan suara.")
                    return
                }
                self?.beginRecorderSession()
            }
        }
    }

    private func beginRecorderSession() {
        audioPlayer?.stop()
        playingEventId = nil

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            showAlert(title: "Gagal Rekam", message: error.localizedDescription)
            return
        }

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("vn_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 22050,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
            recorder.record()
            audioRecorder = recorder
            recordingFileURL = fileURL
            recordingStartDate = Date()

            recordingLabel.text = "🔴 Merekam... 0:00"
            recordingBarHeightConstraint?.constant = 44
            UIView.animate(withDuration: 0.15) {
                self.view.layoutIfNeeded()
            }

            recordingTimer?.invalidate()
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self = self, let start = self.recordingStartDate else { return }
                let secs = Int(Date().timeIntervalSince(start))
                self.recordingLabel.text = String(format: "🔴 Merekam... %d:%02d", secs / 60, secs % 60)
            }
        } catch {
            showAlert(title: "Gagal Rekam", message: error.localizedDescription)
        }
    }

    @objc private func cancelRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        if let url = recordingFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingFileURL = nil
        recordingBarHeightConstraint?.constant = 0
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }
    }

    @objc private func stopAndSendRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil

        let durationMs: UInt
        if let start = recordingStartDate {
            durationMs = UInt(max(1, Date().timeIntervalSince(start) * 1000))
        } else {
            durationMs = 1000
        }

        recordingBarHeightConstraint?.constant = 0
        UIView.animate(withDuration: 0.15) {
            self.view.layoutIfNeeded()
        }

        guard let url = recordingFileURL else { return }
        recordingFileURL = nil

        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)

        var localEcho: MXEvent?
        room.sendVoiceMessage(
            localURL: url,
            mimeType: "audio/mp4",
            duration: durationMs,
            samples: nil,
            threadId: nil,
            localEcho: &localEcho
        ) { [weak self] response in
            self?.handleSendCompletion(localEcho: localEcho, response: response)
        }
        appendLocalEcho(localEcho)
    }

    private func toggleAudioPlayback(for event: MXEvent) {
        guard let eventId = event.eventId else { return }

        if playingEventId == eventId, let player = audioPlayer {
            if player.isPlaying {
                player.pause()
                playingEventId = nil
            } else {
                player.play()
            }
            tableView.reloadData()
            return
        }

        audioPlayer?.stop()
        playingEventId = nil
        tableView.reloadData()

        MatrixService.shared.loadMediaFile(for: event, preferredExtension: "m4a") { [weak self] url in
            guard let self = self, let url = url else {
                self?.showAlert(title: "Audio", message: "Gagal memuat pesan suara.")
                return
            }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
                try AVAudioSession.sharedInstance().setActive(true)
                let player = try AVAudioPlayer(contentsOf: url)
                player.delegate = self
                player.play()
                self.audioPlayer = player
                self.playingEventId = eventId
                self.tableView.reloadData()
            } catch {
                self.showAlert(title: "Gagal Putar Audio", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Putar & Kirim Foto / Video

    @objc private func handleAttach() {
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        if UIImagePickerController.isSourceTypeAvailable(.photoLibrary) {
            sheet.addAction(UIAlertAction(title: "Galeri", style: .default) { [weak self] _ in
                self?.openMediaPicker(source: .photoLibrary)
            })
        }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: "Kamera", style: .default) { [weak self] _ in
                self?.openMediaPicker(source: .camera)
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
    }

    private func openMediaPicker(source: UIImagePickerController.SourceType) {
        let picker = UIImagePickerController()
        picker.sourceType = source
        picker.mediaTypes = [kUTTypeImage as String, kUTTypeMovie as String]
        picker.videoQuality = .typeMedium
        picker.delegate = self
        present(picker, animated: true)
    }

    private func sendPickedImage(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.78) else { return }
        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)
        var localEcho: MXEvent?
        room.sendImage(
            data: data,
            size: image.size,
            mimeType: "image/jpeg",
            thumbnail: nil,
            blurhash: nil,
            threadId: nil,
            localEcho: &localEcho
        ) { [weak self] response in
            self?.handleSendCompletion(localEcho: localEcho, response: response)
        }
        appendLocalEcho(localEcho)
    }

    private func sendPickedVideo(at url: URL) {
        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)
        let thumb = generateVideoThumbnail(url: url)
        var localEcho: MXEvent?
        room.sendVideo(localURL: url, thumbnail: thumb, threadId: nil, localEcho: &localEcho) { [weak self] response in
            self?.handleSendCompletion(localEcho: localEcho, response: response)
        }
        appendLocalEcho(localEcho)
    }

    private func generateVideoThumbnail(url: URL) -> UIImage? {
        let asset = AVAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        if let cgImg = try? generator.copyCGImage(at: CMTime(seconds: 0.2, preferredTimescale: 600), actualTime: nil) {
            return UIImage(cgImage: cgImg)
        }
        return nil
    }

    private func playVideo(for event: MXEvent) {
        MatrixService.shared.loadMediaFile(for: event, preferredExtension: "mp4") { [weak self] url in
            guard let self = self, let url = url else {
                self?.showAlert(title: "Video", message: "Gagal memuat video.")
                return
            }
            let playerVC = AVPlayerViewController()
            playerVC.player = AVPlayer(url: url)
            self.present(playerVC, animated: true) {
                playerVC.player?.play()
            }
        }
    }

    // MARK: - Reaksi & Hapus

    private func toggleReaction(_ emoji: String, on event: MXEvent) {
        guard let eventId = event.eventId,
              let aggregations = MatrixService.shared.session?.aggregations else { return }

        let existing = aggregations.aggregatedReactions(onEvent: eventId, inRoom: room.roomId)?.reactions
            .first(where: { $0.reaction == emoji })

        if existing?.myUserHasReacted == true {
            aggregations.removeReaction(emoji, forEvent: eventId, inRoom: room.roomId, success: {}, failure: { _ in })
        } else {
            aggregations.addReaction(emoji, forEvent: eventId, inRoom: room.roomId, success: {}, failure: { _ in })
        }
    }

    private func confirmDeleteMessage(_ event: MXEvent) {
        guard let eventId = event.eventId else { return }
        let alert = UIAlertController(title: "Hapus Pesan?", message: "Pesan akan dihapus dari obrolan ini.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Batal", style: .cancel))
        alert.addAction(UIAlertAction(title: "Hapus", style: .destructive) { [weak self] _ in
            self?.room.redactEvent(eventId, reason: nil) { _ in }
        })
        present(alert, animated: true)
    }

    private func displaySenderName(for userId: String?) -> String {
        guard let userId = userId else { return "Pengguna" }
        if let name = roomState?.members.memberName(userId), !name.isEmpty {
            return name
        }
        return userId
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension ChatRoomViewController: AVAudioPlayerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        playingEventId = nil
        tableView.reloadData()
    }
}

extension ChatRoomViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}

extension ChatRoomViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        updateTextViewHeight()
        updateActionButtonAppearance()
    }

    private func updateTextViewHeight() {
        let width = textView.bounds.width > 0 ? textView.bounds.width : 200
        let fitting = textView.sizeThatFits(CGSize(width: width, height: 110))
        let clamped = min(max(fitting.height, 40), 100)
        textView.isScrollEnabled = fitting.height > 100
        textViewHeightConstraint?.constant = clamped
    }
}

extension ChatRoomViewController: UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        let mediaType = info[.mediaType] as? String
        if mediaType == (kUTTypeMovie as String), let videoURL = info[.mediaURL] as? URL {
            sendPickedVideo(at: videoURL)
        } else if let image = info[.originalImage] as? UIImage {
            sendPickedImage(image)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }
}

extension ChatRoomViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        return events.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: MessageBubbleCell.reuseId, for: indexPath) as? MessageBubbleCell else {
            return UITableViewCell()
        }
        let event = events[indexPath.row]
        let myId = MatrixService.shared.session?.myUserId
        let isOutgoing = (event.sender == myId)
        let isGroup = !(room.summary?.isDirect ?? true)
        let senderName = isOutgoing ? nil : (isGroup ? displaySenderName(for: event.sender) : nil)

        var showDayHeader = false
        if indexPath.row == 0 {
            showDayHeader = true
        } else {
            let prevTs = events[indexPath.row - 1].originServerTs
            let prevDate = Date(timeIntervalSince1970: TimeInterval(prevTs) / 1000.0)
            let currDate = Date(timeIntervalSince1970: TimeInterval(event.originServerTs) / 1000.0)
            showDayHeader = !Calendar.current.isDate(prevDate, inSameDayAs: currDate)
        }

        let reactions: [MXReactionCount]
        if let eventId = event.eventId,
           let agg = MatrixService.shared.session?.aggregations?.aggregatedReactions(onEvent: eventId, inRoom: room.roomId)?.withNonZeroCount() {
            reactions = agg.reactions
        } else {
            reactions = []
        }

        let isPlayingAudio = (event.eventId != nil && event.eventId == playingEventId)
        let isSelected = (event.eventId != nil && event.eventId == selectedEventForAction?.eventId)
        let isReadByOther = isOutgoing && (event.originServerTs <= latestReadTimestamp)

        cell.configure(
            with: event,
            isOutgoing: isOutgoing,
            senderName: senderName,
            showDayHeader: showDayHeader,
            reactions: reactions,
            isPlayingAudio: isPlayingAudio,
            isSelected: isSelected,
            isReadByOther: isReadByOther,
            callbacks: MessageBubbleCallbacks(
                onImageTap: { [weak self] tappedImage in
                    let preview = ImagePreviewViewController(image: tappedImage)
                    self?.present(preview, animated: true)
                },
                onViewOnceImageTap: { [weak self] in
                    MatrixService.shared.loadImage(for: event) { img in
                        guard let img = img else {
                            self?.showAlert(title: "Foto", message: "Gagal memuat foto sekali lihat.")
                            return
                        }
                        MatrixService.shared.markViewOnceOpened(eventId: event.eventId)
                        self?.tableView.reloadRows(at: [indexPath], with: .none)
                        let preview = ImagePreviewViewController(image: img)
                        self?.present(preview, animated: true)
                    }
                },
                onAudioTap: { [weak self] in
                    self?.toggleAudioPlayback(for: event)
                },
                onVideoTap: { [weak self] in
                    if MatrixService.shared.isViewOnceEvent(event) {
                        MatrixService.shared.markViewOnceOpened(eventId: event.eventId)
                        self?.tableView.reloadRows(at: [indexPath], with: .none)
                    }
                    self?.playVideo(for: event)
                },
                onLinkTap: { url in
                    UIApplication.shared.open(url, options: [:], completionHandler: nil)
                },
                onReactionTap: { [weak self] emoji in
                    self?.toggleReaction(emoji, on: event)
                },
                onSwipeRightReply: { [weak self] in
                    guard !event.isRedactedEvent() else { return }
                    self?.setReplyTarget(event)
                },
                onLongPressSelect: { [weak self] in
                    guard !event.isRedactedEvent() else { return }
                    self?.enterContextualActionMode(for: event, at: indexPath)
                }
            )
        )
        return cell
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView.contentOffset.y < 60,
           !isPaginating,
           !events.isEmpty,
           liveTimeline?.canPaginate(.backwards) == true {
            paginateBackwards(count: 30, scrollToBottomOnFinish: false)
        }

        let contentH = scrollView.contentSize.height
        let visibleH = scrollView.bounds.height
        let distanceFromBottom = contentH - (scrollView.contentOffset.y + visibleH)
        let shouldShow = contentH > visibleH && distanceFromBottom > 140
        updateScrollToBottomVisibility(shouldShow)
    }

    private func updateScrollToBottomVisibility(_ show: Bool) {
        if show && scrollToBottomButton.isHidden {
            scrollToBottomButton.isHidden = false
            view.bringSubviewToFront(scrollToBottomButton)
            UIView.animate(withDuration: 0.18) {
                self.scrollToBottomButton.alpha = 1
            }
        } else if !show && !scrollToBottomButton.isHidden {
            UIView.animate(withDuration: 0.18, animations: {
                self.scrollToBottomButton.alpha = 0
            }, completion: { finished in
                if finished && self.scrollToBottomButton.alpha == 0 {
                    self.scrollToBottomButton.isHidden = true
                }
            })
        }
    }
}

// MARK: - Bubble Pesan Modern ala WhatsApp (Swipe Reply + Long-Press Reaksi)

private struct MessageBubbleCallbacks {
    let onImageTap: (UIImage) -> Void
    let onViewOnceImageTap: () -> Void
    let onAudioTap: () -> Void
    let onVideoTap: () -> Void
    let onLinkTap: (URL) -> Void
    let onReactionTap: (String) -> Void
    let onSwipeRightReply: () -> Void
    let onLongPressSelect: () -> Void
}

private final class MessageBubbleCell: UITableViewCell {
    static let reuseId = "MessageBubbleCell"

    private let dayPillLabel = UILabel()
    private var dayPillTopConstraint: NSLayoutConstraint?
    private var dayPillHeightConstraint: NSLayoutConstraint?

    private let swipeReplyIndicator = UIImageView()
    private let bubbleView = UIView()
    private let bubbleStack = UIStackView()

    private let senderLabel = UILabel()
    private let messageImageView = UIImageView()
    private var imageHeightConstraint: NSLayoutConstraint?

    private let mediaActionButton = UIButton(type: .system)
    private var mediaButtonHeightConstraint: NSLayoutConstraint?

    private let messageLabel = UILabel()

    private let linkPreviewCard = UIView()
    private let linkTitleLabel = UILabel()
    private let linkHostLabel = UILabel()

    private let metaStack = UIStackView()
    private let metaLabel = UILabel()
    private let statusIconView = UIImageView()
    private let reactionsStack = UIStackView()

    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var reactionsLeadingConstraint: NSLayoutConstraint?
    private var reactionsTrailingConstraint: NSLayoutConstraint?

    private var currentEventId: String?
    private var loadedImage: UIImage?
    private var detectedURL: URL?
    private var callbacks: MessageBubbleCallbacks?
    private var mediaMode: MediaTapMode = .none
    private var swipeTriggered = false
    private var swipePanGesture: UIPanGestureRecognizer?

    private enum MediaTapMode {
        case none
        case audio
        case video
        case viewOnceImage
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .clear
        selectionStyle = .none
        setupUI()
        setupGestures()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupGestures() {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSwipePan(_:)))
        pan.cancelsTouchesInView = false
        self.swipePanGesture = pan
        self.addGestureRecognizer(pan)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        bubbleView.addGestureRecognizer(longPress)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer == swipePanGesture, let pan = gestureRecognizer as? UIPanGestureRecognizer {
            let v = pan.velocity(in: self)
            return v.x > 65 && abs(v.x) > abs(v.y) * 2.6
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    @objc private func handleSwipePan(_ pan: UIPanGestureRecognizer) {
        let dx = max(0, min(pan.translation(in: contentView).x, 76))
        switch pan.state {
        case .began:
            swipeTriggered = false
        case .changed:
            bubbleView.transform = CGAffineTransform(translationX: dx, y: 0)
            reactionsStack.transform = CGAffineTransform(translationX: dx, y: 0)
            swipeReplyIndicator.alpha = min(1.0, dx / 48.0)
            if dx >= 50 && !swipeTriggered {
                swipeTriggered = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
        case .ended, .cancelled:
            let shouldTrigger = swipeTriggered
            UIView.animate(withDuration: 0.2, animations: {
                self.bubbleView.transform = .identity
                self.reactionsStack.transform = .identity
                self.swipeReplyIndicator.alpha = 0
            })
            if shouldTrigger {
                callbacks?.onSwipeRightReply()
            }
        default:
            break
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            callbacks?.onLongPressSelect()
        }
    }

    private func setupUI() {
        dayPillLabel.font = UIFont.boldSystemFont(ofSize: 11)
        dayPillLabel.textColor = Theme.secondaryText
        dayPillLabel.backgroundColor = UIColor.white.withAlphaComponent(0.9)
        dayPillLabel.textAlignment = .center
        dayPillLabel.layer.cornerRadius = 10
        dayPillLabel.clipsToBounds = true
        dayPillLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dayPillLabel)

        swipeReplyIndicator.image = IconFactory.reply(size: 18, color: Theme.waTealGreen)
        swipeReplyIndicator.tintColor = Theme.waTealGreen
        swipeReplyIndicator.alpha = 0
        swipeReplyIndicator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(swipeReplyIndicator)

        bubbleView.layer.cornerRadius = 12
        bubbleView.layer.shadowColor = UIColor.black.cgColor
        bubbleView.layer.shadowOpacity = 0.06
        bubbleView.layer.shadowOffset = CGSize(width: 0, height: 1)
        bubbleView.layer.shadowRadius = 1.5
        bubbleView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bubbleView)

        senderLabel.font = UIFont.boldSystemFont(ofSize: 12.5)
        senderLabel.numberOfLines = 1

        messageImageView.contentMode = .scaleAspectFill
        messageImageView.clipsToBounds = true
        messageImageView.layer.cornerRadius = 8
        messageImageView.isUserInteractionEnabled = true
        messageImageView.backgroundColor = UIColor(white: 0.92, alpha: 1)
        messageImageView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleImageTap)))

        let imgHeight = messageImageView.heightAnchor.constraint(equalToConstant: 170)
        imageHeightConstraint = imgHeight

        mediaActionButton.backgroundColor = UIColor(red: 240/255, green: 244/255, blue: 242/255, alpha: 1)
        mediaActionButton.setTitleColor(Theme.waTealGreen, for: .normal)
        mediaActionButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 13.5)
        mediaActionButton.layer.cornerRadius = 8
        mediaActionButton.contentHorizontalAlignment = .left
        mediaActionButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        mediaActionButton.addTarget(self, action: #selector(handleMediaButtonTap), for: .touchUpInside)
        let mediaBtnHeight = mediaActionButton.heightAnchor.constraint(equalToConstant: 36)
        mediaButtonHeightConstraint = mediaBtnHeight

        messageLabel.textColor = Theme.primaryText
        messageLabel.numberOfLines = 0

        linkPreviewCard.backgroundColor = UIColor(white: 0.95, alpha: 0.9)
        linkPreviewCard.layer.cornerRadius = 8
        linkPreviewCard.clipsToBounds = true
        linkPreviewCard.isUserInteractionEnabled = true
        linkPreviewCard.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleLinkCardTap)))

        let linkAccent = UIView()
        linkAccent.backgroundColor = Theme.waTealGreen
        linkAccent.translatesAutoresizingMaskIntoConstraints = false

        linkTitleLabel.font = UIFont.boldSystemFont(ofSize: 12.5)
        linkTitleLabel.textColor = Theme.primaryText
        linkTitleLabel.numberOfLines = 2

        linkHostLabel.font = UIFont.systemFont(ofSize: 11)
        linkHostLabel.textColor = Theme.waTealGreen
        linkHostLabel.numberOfLines = 1

        let linkStack = UIStackView(arrangedSubviews: [linkTitleLabel, linkHostLabel])
        linkStack.axis = .vertical
        linkStack.spacing = 2
        linkStack.translatesAutoresizingMaskIntoConstraints = false

        linkPreviewCard.addSubview(linkAccent)
        linkPreviewCard.addSubview(linkStack)

        NSLayoutConstraint.activate([
            linkAccent.leadingAnchor.constraint(equalTo: linkPreviewCard.leadingAnchor),
            linkAccent.topAnchor.constraint(equalTo: linkPreviewCard.topAnchor),
            linkAccent.bottomAnchor.constraint(equalTo: linkPreviewCard.bottomAnchor),
            linkAccent.widthAnchor.constraint(equalToConstant: 3.5),

            linkStack.leadingAnchor.constraint(equalTo: linkAccent.trailingAnchor, constant: 8),
            linkStack.trailingAnchor.constraint(equalTo: linkPreviewCard.trailingAnchor, constant: -8),
            linkStack.topAnchor.constraint(equalTo: linkPreviewCard.topAnchor, constant: 6),
            linkStack.bottomAnchor.constraint(equalTo: linkPreviewCard.bottomAnchor, constant: -6)
        ])

        metaLabel.font = UIFont.systemFont(ofSize: 11)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.textAlignment = .right

        statusIconView.contentMode = .scaleAspectFit
        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusIconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        statusIconView.heightAnchor.constraint(equalToConstant: 13).isActive = true

        let metaSpacer = UIView()
        metaSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        metaStack.axis = .horizontal
        metaStack.spacing = 4
        metaStack.alignment = .center
        metaStack.addArrangedSubview(metaSpacer)
        metaStack.addArrangedSubview(metaLabel)
        metaStack.addArrangedSubview(statusIconView)

        reactionsStack.axis = .horizontal
        reactionsStack.spacing = 4
        reactionsStack.alignment = .leading
        reactionsStack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(reactionsStack)

        bubbleStack.axis = .vertical
        bubbleStack.spacing = 5
        bubbleStack.translatesAutoresizingMaskIntoConstraints = false
        bubbleStack.addArrangedSubview(senderLabel)
        bubbleStack.addArrangedSubview(messageImageView)
        bubbleStack.addArrangedSubview(mediaActionButton)
        bubbleStack.addArrangedSubview(messageLabel)
        bubbleStack.addArrangedSubview(linkPreviewCard)
        bubbleStack.addArrangedSubview(metaStack)
        bubbleView.addSubview(bubbleStack)

        let dayTop = dayPillLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6)
        let dayHeight = dayPillLabel.heightAnchor.constraint(equalToConstant: 22)
        dayPillTopConstraint = dayTop
        dayPillHeightConstraint = dayHeight

        let lead = bubbleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        let trail = bubbleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        leadingConstraint = lead
        trailingConstraint = trail

        let reactLead = reactionsStack.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 6)
        let reactTrail = reactionsStack.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -6)
        reactionsLeadingConstraint = reactLead
        reactionsTrailingConstraint = reactTrail

        NSLayoutConstraint.activate([
            dayTop,
            dayPillLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            dayHeight,
            dayPillLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),

            swipeReplyIndicator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            swipeReplyIndicator.centerYAnchor.constraint(equalTo: bubbleView.centerYAnchor),
            swipeReplyIndicator.widthAnchor.constraint(equalToConstant: 20),
            swipeReplyIndicator.heightAnchor.constraint(equalToConstant: 20),

            bubbleView.topAnchor.constraint(equalTo: dayPillLabel.bottomAnchor, constant: 4),
            bubbleView.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.80),
            bubbleView.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),

            reactionsStack.topAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: 2),
            reactionsStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),

            bubbleStack.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 7),
            bubbleStack.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -6),
            bubbleStack.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 10),
            bubbleStack.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -10),

            imgHeight,
            mediaBtnHeight
        ])
    }

    func configure(
        with event: MXEvent,
        isOutgoing: Bool,
        senderName: String?,
        showDayHeader: Bool,
        reactions: [MXReactionCount],
        isPlayingAudio: Bool,
        isSelected: Bool,
        isReadByOther: Bool,
        callbacks: MessageBubbleCallbacks
    ) {
        self.callbacks = callbacks
        self.currentEventId = event.eventId
        self.loadedImage = nil
        self.detectedURL = nil
        self.mediaMode = .none

        backgroundColor = isSelected ? Theme.waTealGreen.withAlphaComponent(0.14) : .clear

        if showDayHeader {
            dayPillLabel.isHidden = false
            dayPillLabel.text = "  \(Theme.formatDayHeader(event.originServerTs))  "
            dayPillTopConstraint?.constant = 8
            dayPillHeightConstraint?.constant = 22
        } else {
            dayPillLabel.isHidden = true
            dayPillTopConstraint?.constant = 0
            dayPillHeightConstraint?.constant = 0
        }

        dayPillLabel.textColor = Theme.secondaryText
        dayPillLabel.backgroundColor = Theme.dayPillBackground
        bubbleView.backgroundColor = isOutgoing ? Theme.waOutgoingBubble : Theme.waIncomingBubble
        mediaActionButton.backgroundColor = Theme.mediaButtonBackground
        linkPreviewCard.backgroundColor = Theme.linkCardBackground
        linkTitleLabel.textColor = Theme.primaryText
        metaLabel.textColor = Theme.secondaryText
        leadingConstraint?.isActive = !isOutgoing
        trailingConstraint?.isActive = isOutgoing
        reactionsLeadingConstraint?.isActive = !isOutgoing
        reactionsTrailingConstraint?.isActive = isOutgoing

        if let senderName = senderName {
            senderLabel.isHidden = false
            senderLabel.text = senderName
            senderLabel.textColor = Theme.avatarColor(for: event.sender ?? senderName)
        } else {
            senderLabel.isHidden = true
        }

        messageLabel.font = UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize)
        linkPreviewCard.isHidden = true
        messageImageView.isHidden = true
        imageHeightConstraint?.constant = 0
        mediaActionButton.isHidden = true
        mediaButtonHeightConstraint?.constant = 0

        if event.isRedactedEvent() {
            messageLabel.isHidden = false
            messageLabel.text = "🚫 Pesan ini telah dihapus"
            messageLabel.textColor = Theme.secondaryText
        } else if event.eventType == .roomEncrypted {
            messageLabel.isHidden = false
            messageLabel.textColor = Theme.secondaryText
            if event.decryptionError != nil {
                messageLabel.text = "🔒 Pesan terenkripsi (verifikasi / masukkan Recovery Key di Pengaturan)"
            } else {
                messageLabel.text = "⏳ Mendekripsi pesan..."
            }
        } else {
            configureDecryptedContent(event, isPlayingAudio: isPlayingAudio)
        }

        configureReactions(reactions)

        let timeText = Theme.formatMessageTime(event.originServerTs)
        let editedTag = event.contentHasBeenEdited() ? "diedit · " : ""
        if isOutgoing {
            switch event.sentState {
            case MXEventSentStateSent:
                metaLabel.text = "\(editedTag)\(timeText)"
                statusIconView.isHidden = false
                let color = isReadByOther ? Theme.waReadBlue : Theme.secondaryText
                statusIconView.image = IconFactory.doubleCheck(width: 18, height: 13, color: color)
                statusIconView.tintColor = color
            case MXEventSentStateFailed:
                metaLabel.text = "⚠️ \(editedTag)\(timeText)"
                statusIconView.isHidden = true
            default:
                metaLabel.text = "\(editedTag)\(timeText)"
                statusIconView.isHidden = false
                statusIconView.image = IconFactory.singleCheck(size: 13, color: Theme.secondaryText)
                statusIconView.tintColor = Theme.secondaryText
            }
        } else {
            metaLabel.text = "\(editedTag)\(timeText)"
            statusIconView.isHidden = true
        }
    }

    private func configureDecryptedContent(_ event: MXEvent, isPlayingAudio: Bool) {
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let body = (content["body"] as? String) ?? ""
        let info = content["info"] as? [String: Any]
        let isViewOnce = MatrixService.shared.isViewOnceEvent(event)
        let viewOnceOpened = MatrixService.shared.hasOpenedViewOnce(eventId: event.eventId)

        if msgType == "m.image" {
            if isViewOnce {
                mediaActionButton.isHidden = false
                mediaButtonHeightConstraint?.constant = 38
                if viewOnceOpened {
                    mediaMode = .none
                    mediaActionButton.setTitle("👁️ Foto Sekali Lihat (Sudah dibuka)", for: .normal)
                } else {
                    mediaMode = .viewOnceImage
                    mediaActionButton.setTitle("👁️ Foto Sekali Lihat — Ketuk untuk buka", for: .normal)
                }
                messageLabel.isHidden = true
                return
            }

            messageImageView.isHidden = false
            messageImageView.image = nil
            imageHeightConstraint?.constant = 170

            let expectedId = event.eventId
            MatrixService.shared.loadImage(for: event) { [weak self] img in
                guard let self = self, self.currentEventId == expectedId else { return }
                self.loadedImage = img
                self.messageImageView.image = img
            }

            if !body.isEmpty && !body.lowercased().hasSuffix(".jpg") && !body.lowercased().hasSuffix(".png") {
                messageLabel.isHidden = false
                messageLabel.text = body
                messageLabel.textColor = Theme.primaryText
            } else {
                messageLabel.isHidden = true
            }
            return
        }

        if msgType == "m.audio" {
            mediaMode = .audio
            mediaActionButton.isHidden = false
            mediaButtonHeightConstraint?.constant = 38
            let durMs = (info?["duration"] as? Int) ?? 0
            let secs = max(1, durMs / 1000)
            let durStr = durMs > 0 ? String(format: " (%d:%02d)", secs / 60, secs % 60) : ""
            let icon = isPlayingAudio ? "⏸ Jeda Pesan Suara" : "▶ Putar Pesan Suara"
            mediaActionButton.setTitle("\(icon)\(durStr)", for: .normal)
            messageLabel.isHidden = true
            return
        }

        if msgType == "m.video" {
            mediaActionButton.isHidden = false
            mediaButtonHeightConstraint?.constant = 38
            if isViewOnce && viewOnceOpened {
                mediaMode = .none
                mediaActionButton.setTitle("👁️ Video Sekali Lihat (Sudah dibuka)", for: .normal)
            } else {
                mediaMode = .video
                let durMs = (info?["duration"] as? Int) ?? 0
                let secs = max(1, durMs / 1000)
                let durStr = durMs > 0 ? String(format: " (%d:%02d)", secs / 60, secs % 60) : ""
                let prefix = isViewOnce ? "👁️ Video Sekali Lihat" : "🎬 Putar Video"
                mediaActionButton.setTitle("\(prefix)\(durStr)", for: .normal)
            }
            messageLabel.isHidden = true
            return
        }

        if msgType == "m.file" {
            messageLabel.isHidden = false
            messageLabel.textColor = Theme.primaryText
            messageLabel.text = "📎 Berkas: \(body)"
            return
        }

        messageLabel.isHidden = false
        messageLabel.textColor = Theme.primaryText
        messageLabel.text = body.isEmpty ? "(Pesan kosong)" : body

        if let url = LinkPreviewService.shared.firstURL(in: body) {
            detectedURL = url
            let expectedId = event.eventId
            LinkPreviewService.shared.fetchMetadata(for: url) { [weak self] meta in
                guard let self = self, self.currentEventId == expectedId, let meta = meta else { return }
                self.linkPreviewCard.isHidden = false
                self.linkTitleLabel.text = meta.title
                self.linkHostLabel.text = meta.host
            }
        }
    }

    private func configureReactions(_ reactions: [MXReactionCount]) {
        for view in reactionsStack.arrangedSubviews {
            reactionsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        guard !reactions.isEmpty else {
            reactionsStack.isHidden = true
            return
        }

        reactionsStack.isHidden = false
        for item in reactions.prefix(6) {
            let btn = UIButton(type: .system)
            btn.setTitle("\(item.reaction) \(item.count)", for: .normal)
            btn.titleLabel?.font = UIFont.systemFont(ofSize: 12)
            let activeTextColor = Theme.isDark ? UIColor.white : Theme.waHeaderGreen
            btn.setTitleColor(item.myUserHasReacted ? activeTextColor : Theme.primaryText, for: .normal)
            btn.backgroundColor = item.myUserHasReacted ? Theme.waOutgoingBubble : Theme.cardBackground
            btn.layer.cornerRadius = 11
            btn.layer.borderWidth = 0.5
            btn.layer.borderColor = Theme.separatorColor.cgColor
            btn.layer.borderColor = Theme.separatorColor.cgColor
            btn.contentEdgeInsets = UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
            btn.accessibilityLabel = item.reaction
            btn.addTarget(self, action: #selector(handleReactionPillTap(_:)), for: .touchUpInside)
            reactionsStack.addArrangedSubview(btn)
        }
    }

    @objc private func handleImageTap() {
        if let img = loadedImage {
            callbacks?.onImageTap(img)
        }
    }

    @objc private func handleMediaButtonTap() {
        switch mediaMode {
        case .audio:
            callbacks?.onAudioTap()
        case .video:
            callbacks?.onVideoTap()
        case .viewOnceImage:
            callbacks?.onViewOnceImageTap()
        case .none:
            break
        }
    }

    @objc private func handleLinkCardTap() {
        if let url = detectedURL {
            callbacks?.onLinkTap(url)
        }
    }

    @objc private func handleReactionPillTap(_ sender: UIButton) {
        if let emoji = sender.accessibilityLabel {
            callbacks?.onReactionTap(emoji)
        }
    }
}

// MARK: - Helper Localizer Reply & Preview Gambar

private final class ReplyStringLocalizer: NSObject, MXSendReplyEventStringLocalizerProtocol {
    func senderSentAnImage() -> String { return "mengirim gambar" }
    func senderSentAVideo() -> String { return "mengirim video" }
    func senderSentAnAudioFile() -> String { return "mengirim audio" }
    func senderSentAVoiceMessage() -> String { return "mengirim pesan suara" }
    func senderSentAFile() -> String { return "mengirim berkas" }
    func senderSentTheirLocation() -> String { return "mengirim lokasi" }
    func senderSentTheirLiveLocation() -> String { return "berbagi lokasi langsung" }
    func messageToReplyToPrefix() -> String { return "Membalas:" }
}

private final class ImagePreviewViewController: UIViewController {
    private let image: UIImage

    init(image: UIImage) {
        self.image = image
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let iv = UIImageView(image: image)
        iv.contentMode = .scaleAspectFit
        iv.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(iv)

        let closeBtn = UIButton(type: .system)
        closeBtn.setTitle("Tutup", for: .normal)
        closeBtn.setTitleColor(.white, for: .normal)
        closeBtn.titleLabel?.font = UIFont.boldSystemFont(ofSize: 16)
        closeBtn.addTarget(self, action: #selector(closeSelf), for: .touchUpInside)
        closeBtn.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeBtn)

        NSLayoutConstraint.activate([
            iv.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            iv.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            iv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            iv.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            closeBtn.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            closeBtn.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)
        ])
    }

    @objc private func closeSelf() {
        dismiss(animated: true)
    }
}
