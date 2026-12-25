import UIKit
import AVFoundation
import AVKit
import MobileCoreServices
import MatrixSDK
import SDWebImage

final class ChatRoomViewController: UIViewController {

    private let room: MXRoom
    private var liveTimeline: MXEventTimeline?
    private var timelineListener: Any?
    private var reactionListener: Any?
    private var editListener: Any?
    private var roomState: MXRoomState?

    private var events: [MXEvent] = []
    private var cachedRowHeights: [String: CGFloat] = [:]
    private var pendingBubbleAnimEventIds = Set<String>()
    private var eventIds = Set<String>()
    private var eventsById: [String: MXEvent] = [:]
    private var replyTargetEvent: MXEvent?
    private var editTargetEvent: MXEvent?
    private var selectedEventForAction: MXEvent?
    private var isPaginating = false
    private var hasAppliedInitialScroll = false
    private let initialUnreadCount: Int
    private let initialReadMarkerEventId: String?
    private var preservedReplyByEventId: [String: ReplyPreviewInfo] = [:]
    private var latestReadTimestamp: UInt64 = 0
    private var reloadWorkItem: DispatchWorkItem?
    private var decryptRetryWorkItem: DispatchWorkItem?
    private var lastDecryptRetryAt: Date = .distantPast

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
    private let scrollUnreadBadgeLabel = UILabel()
    private var unreadIncomingWhileScrolledUp = 0
    private let floatingDateContainer = UIView()
    private let floatingDateLabel = UILabel()
    private var floatingDateHideWorkItem: DispatchWorkItem?

    // Floating reaction bar saat pesan ditekan tahan
    private let reactionOverlay = UIView()
    private let reactionBackdropView = UIView()
    private let reactionBar = UIView()
    private weak var reactionEditButton: UIButton?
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
    private let placeholderLabel = UILabel()
    private let inlineRecView = UIView()
    private let inlineRecDot = UIView()
    private let inlineRecTimeLabel = UILabel()
    private let inlineRecWaveStack = UIStackView()
    private var inlineRecWaveBars: [UIView] = []
    private var isRecordingVoice: Bool { return audioRecorder != nil }
    private let actionButton = UIButton(type: .system)
    private var composerBottomConstraint: NSLayoutConstraint?
    private var textViewHeightConstraint: NSLayoutConstraint?

    private let replyLocalizer = ReplyStringLocalizer()
    private static let quickReactions = ["👍", "😅", "😁", "😌", "😭", "🙏"]

    init(room: MXRoom) {
        self.room = room
        self.initialUnreadCount = Int(room.summary?.notificationCount ?? 0)
        self.initialReadMarkerEventId = room.accountData?.readMarkerEventId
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
        decryptRetryWorkItem?.cancel()
        floatingDateHideWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override var prefersStatusBarHidden: Bool { return true }

    private let customStatusBar = CustomStatusBarView(title: "")
    private var dockedKeyboard: CustomKeyboardView?

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationController?.setNavigationBarHidden(true, animated: false)
        setupNormalHeader()
        setupTableView()
        setupComposer()
        setupFloatingDatePill()
        setupScrollToBottomButton()
        setupReactionOverlay()
        customStatusBar.isHidden = true
        customStatusBar.setTitle(MatrixService.shared.displayName(for: room))
        customStatusBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(customStatusBar)
        NSLayoutConstraint.activate([
            customStatusBar.topAnchor.constraint(equalTo: view.topAnchor),
            customStatusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            customStatusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        setupDockedKeyboardIfNeeded()
        setupObservers()
        applyTheme()
        customStatusBar.applyTheme()
        setupAggregationListeners()
        updateActionButtonAppearance()

        DispatchQueue.main.async { [weak self] in
            self?.setupTimeline()
        }
    }

    private func setupDockedKeyboardIfNeeded() {
        bindSharedKeyboard()
    }

    private func bindSharedKeyboard() {
        guard let shell = KeyboardShellViewController.shared else { return }
        shell.updateKeyboardVisibility()
        let kb = shell.keyboardView
        kb.setInChatMode(true)
        kb.onInsertText = { [weak self] text in
            guard let self = self else { return }
            self.textView.insertText(text)
            self.textViewDidChange(self.textView)
        }
        kb.onDeleteBackward = { [weak self] in
            guard let self = self else { return }
            self.textView.deleteBackward()
            self.textViewDidChange(self.textView)
        }
        kb.onReplaceLastCharacter = { [weak self] rep in
            guard let self = self else { return }
            self.textView.deleteBackward()
            self.textView.insertText(rep)
            self.textViewDidChange(self.textView)
        }
        kb.onReturn = { [weak self] in
            self?.handleActionButtonTap()
        }
        kb.onShortcutBack = { [weak self] in
            self?.navigationController?.popViewController(animated: true)
        }
        kb.onShortcutSelect = {}
        kb.onShortcutSettings = { [weak self] in
            guard let self = self else { return }
            self.navigationController?.setNavigationBarHidden(false, animated: false)
            self.navigationController?.pushViewController(SettingsViewController(), animated: true)
        }
        kb.onScrollDelta = { [weak self] dy in
            guard let self = self else { return }
            if !self.reactionOverlay.isHidden {
                self.exitContextualActionMode()
            }
            let minY = -self.tableView.contentInset.top
            let maxY = max(minY, self.tableView.contentSize.height - self.tableView.bounds.height + self.tableView.contentInset.bottom)
            let nextY = min(max(minY, self.tableView.contentOffset.y - dy * 1.15), maxY)
            self.tableView.contentOffset = CGPoint(x: 0, y: nextY)
        }
        kb.onScrollUp = { [weak self] in
            guard let self = self else { return }
            let nextY = max(-self.tableView.contentInset.top, self.tableView.contentOffset.y - 120)
            self.tableView.setContentOffset(CGPoint(x: 0, y: nextY), animated: false)
        }
        kb.onScrollDown = { [weak self] in
            guard let self = self else { return }
            let maxY = max(0, self.tableView.contentSize.height - self.tableView.bounds.height + self.tableView.contentInset.bottom)
            let nextY = min(maxY, self.tableView.contentOffset.y + 120)
            self.tableView.setContentOffset(CGPoint(x: 0, y: nextY), animated: false)
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        KeyboardShellViewController.shared?.setStatusBarTitle(MatrixService.shared.displayName(for: room))
        KeyboardShellViewController.shared?.applyShellTheme()
        bindSharedKeyboard()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if Theme.keyboardMode != .system {
            textView.becomeFirstResponder()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        audioPlayer?.stop()
        playingEventId = nil
        if navigationController?.interactivePopGestureRecognizer?.delegate === self {
            navigationController?.interactivePopGestureRecognizer?.delegate = nil
        }
        if let last = events.last,
           let myId = MatrixService.shared.session?.myUserId?.lowercased(),
           last.sender?.lowercased() == myId {
            MatrixService.shared.recordOutgoingLastMessage(event: last, serverEventId: last.eventId, in: room.roomId)
            NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
        }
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
        contextBarView.backgroundColor = Theme.cardBackground
        contextBarView.layer.cornerRadius = 18
        contextBarView.layer.shadowColor = UIColor.black.cgColor
        contextBarView.layer.shadowOpacity = 0.08
        contextBarView.layer.shadowRadius = 4
        contextBarView.layer.shadowOffset = CGSize(width: 0, height: 1)
        contextLabel.textColor = Theme.primaryText
        contextCloseButton.setImage(IconFactory.close(size: 14, color: Theme.secondaryText), for: .normal)
        contextCloseButton.tintColor = Theme.secondaryText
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
        floatingDateContainer.backgroundColor = Theme.dayPillBackground
        floatingDateLabel.textColor = Theme.secondaryText
        tableView.reloadData()
    }

    // MARK: - Header Normal & Contextual Action Bar ala WhatsApp

    private func setupNormalHeader() {
        selectedEventForAction = nil
        navigationItem.hidesBackButton = true
        navigationItem.titleView = nil
        navigationItem.leftItemsSupplementBackButton = false
        navigationItem.rightBarButtonItems = nil
        navigationController?.interactivePopGestureRecognizer?.delegate = self

        let name = MatrixService.shared.displayName(for: room)
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false

        let backBtn = UIButton(type: .system)
        backBtn.setImage(IconFactory.backChevron(size: 20, color: .white), for: .normal)
        backBtn.tintColor = .white
        backBtn.addTarget(self, action: #selector(handleBackTap), for: .touchUpInside)
        backBtn.translatesAutoresizingMaskIntoConstraints = false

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

        container.addSubview(backBtn)
        container.addSubview(avatar)
        container.addSubview(nameLbl)

        let availableWidth = max(210, UIScreen.main.bounds.width - 32)
        NSLayoutConstraint.activate([
            backBtn.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: -4),
            backBtn.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            backBtn.widthAnchor.constraint(equalToConstant: 24),
            backBtn.heightAnchor.constraint(equalToConstant: 36),

            avatar.leadingAnchor.constraint(equalTo: backBtn.trailingAnchor, constant: 4),
            avatar.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34),
            avatar.heightAnchor.constraint(equalToConstant: 34),

            initLbl.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            initLbl.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),

            avatarImageView.topAnchor.constraint(equalTo: avatar.topAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatar.bottomAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatar.trailingAnchor),

            nameLbl.leadingAnchor.constraint(equalTo: avatar.trailingAnchor, constant: 8),
            nameLbl.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -8),
            nameLbl.centerYAnchor.constraint(equalTo: container.centerYAnchor),

            container.heightAnchor.constraint(equalToConstant: 38),
            container.widthAnchor.constraint(equalToConstant: availableWidth)
        ])

        navigationItem.leftBarButtonItem = UIBarButtonItem(customView: container)
    }

    @objc private func handleBackTap() {
        view.endEditing(true)
        navigationController?.popViewController(animated: true)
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
            image: IconFactory.close(size: 18, color: .white),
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
        UIView.performWithoutAnimation {
            if indexPath.row < tableView.numberOfRows(inSection: 0) {
                tableView.reloadRows(at: [indexPath], with: .none)
            }
        }
    }

    @objc private func exitContextualActionMode() {
        let prevEventId = selectedEventForAction?.eventId
        selectedEventForAction = nil
        setupNormalHeader()
        if let prevId = prevEventId,
           let idx = events.firstIndex(where: { $0.eventId == prevId }),
           idx < tableView.numberOfRows(inSection: 0) {
            UIView.performWithoutAnimation {
                tableView.reloadRows(at: [IndexPath(row: idx, section: 0)], with: .none)
            }
        }
        UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
            self.reactionOverlay.alpha = 0
            self.reactionBar.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        }, completion: { _ in
            self.reactionOverlay.isHidden = true
            self.reactionOverlay.alpha = 1
            self.reactionBar.transform = .identity
        })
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
        guard let event = selectedEventForAction, canEditEvent(event) else { return }
        exitContextualActionMode()
        setEditTarget(event)
    }

    private func canEditEvent(_ event: MXEvent) -> Bool {
        let myId = MatrixService.shared.session?.myUserId?.lowercased()
        let isOutgoing = (event.sender?.lowercased() == myId)
        let msgType = event.content?["msgtype"] as? String
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        let ageMs = nowMs > event.originServerTs ? (nowMs - event.originServerTs) : 0
        let fifteenMinMs: UInt64 = 15 * 60 * 1000
        return isOutgoing && msgType == "m.text" && ageMs <= fifteenMinMs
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
                    guard let self = self, let nav = self.navigationController else { return }
                    let chatVC = ChatRoomViewController(room: targetRoom)
                    if let root = nav.viewControllers.first {
                        nav.setViewControllers([root, chatVC], animated: true)
                    } else {
                        nav.pushViewController(chatVC, animated: true)
                    }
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
        reactionBar.layer.cornerRadius = 20
        reactionBar.layer.shadowRadius = 10
        reactionBar.translatesAutoresizingMaskIntoConstraints = false

        let mainStack = UIStackView()
        mainStack.axis = .vertical
        mainStack.spacing = 4
        mainStack.distribution = .fillEqually
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        let emojiRow = UIStackView()
        emojiRow.axis = .horizontal
        emojiRow.spacing = 4
        emojiRow.distribution = .fillEqually

        for emoji in Self.quickReactions {
            let btn = UIButton(type: .system)
            btn.setTitle(emoji, for: .normal)
            EmojiFixHelper.setupEmojiButton(btn, fontSize: 22)
            btn.accessibilityLabel = emoji
            btn.addTarget(self, action: #selector(handleFloatingEmojiTap(_:)), for: .touchUpInside)
            emojiRow.addArrangedSubview(btn)
        }

        let actionsRow = UIStackView()
        actionsRow.axis = .horizontal
        actionsRow.spacing = 12
        actionsRow.distribution = .fillEqually

        let replyBtn = UIButton(type: .system)
        replyBtn.setImage(IconFactory.reply(size: 18, color: Theme.waTealGreen), for: .normal)
        replyBtn.tintColor = Theme.waTealGreen
        replyBtn.addTarget(self, action: #selector(handleContextualReply), for: .touchUpInside)
        actionsRow.addArrangedSubview(replyBtn)

        let editBtn = UIButton(type: .system)
        editBtn.setImage(IconFactory.editPencil(size: 18, color: Theme.waTealGreen), for: .normal)
        editBtn.tintColor = Theme.waTealGreen
        editBtn.addTarget(self, action: #selector(handleContextualEdit), for: .touchUpInside)
        actionsRow.addArrangedSubview(editBtn)
        reactionEditButton = editBtn

        let forwardBtn = UIButton(type: .system)
        forwardBtn.setImage(IconFactory.forward(size: 18, color: Theme.waTealGreen), for: .normal)
        forwardBtn.tintColor = Theme.waTealGreen
        forwardBtn.addTarget(self, action: #selector(handleContextualForward), for: .touchUpInside)
        actionsRow.addArrangedSubview(forwardBtn)

        let deleteBtn = UIButton(type: .system)
        deleteBtn.setImage(IconFactory.trash(size: 18, color: UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)), for: .normal)
        deleteBtn.tintColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
        deleteBtn.addTarget(self, action: #selector(handleContextualDelete), for: .touchUpInside)
        actionsRow.addArrangedSubview(deleteBtn)

        mainStack.addArrangedSubview(emojiRow)
        mainStack.addArrangedSubview(actionsRow)

        reactionBar.addSubview(mainStack)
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

            mainStack.topAnchor.constraint(equalTo: reactionBar.topAnchor, constant: 6),
            mainStack.bottomAnchor.constraint(equalTo: reactionBar.bottomAnchor, constant: -6),
            mainStack.leadingAnchor.constraint(equalTo: reactionBar.leadingAnchor, constant: 12),
            mainStack.trailingAnchor.constraint(equalTo: reactionBar.trailingAnchor, constant: -12),
            topConstraint,
            reactionBar.heightAnchor.constraint(equalToConstant: 84),
            reactionBar.widthAnchor.constraint(equalToConstant: 268),
            reactionBar.centerXAnchor.constraint(equalTo: reactionOverlay.centerXAnchor)
        ])
    }

    private func showFloatingReactionBar(forCellAt indexPath: IndexPath) {
        if let ev = selectedEventForAction {
            let editable = canEditEvent(ev)
            reactionEditButton?.isEnabled = editable
            reactionEditButton?.alpha = editable ? 1.0 : 0.3
        }
        let cellRect = tableView.rectForRow(at: indexPath)
        let rectInOverlay = tableView.convert(cellRect, to: reactionOverlay)
        let maxY = max(12, reactionOverlay.bounds.height - 64)
        let targetY = rectInOverlay.minY > 64 ? rectInOverlay.minY - 54 : min(rectInOverlay.maxY + 6, maxY)
        reactionBarTopConstraint?.constant = max(12, min(targetY, maxY))

        reactionOverlay.alpha = 0
        reactionOverlay.isHidden = false
        view.bringSubviewToFront(reactionOverlay)
        reactionBar.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        UIView.animate(
            withDuration: 0.24,
            delay: 0,
            usingSpringWithDamping: 0.78,
            initialSpringVelocity: 0.6,
            options: [.curveEaseOut],
            animations: {
                self.reactionOverlay.alpha = 1
                self.reactionBar.transform = .identity
            }
        )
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
        tableView.alpha = 0
        tableView.register(MessageBubbleCell.self, forCellReuseIdentifier: MessageBubbleCell.reuseId)
        let dismissTap = UITapGestureRecognizer(target: self, action: #selector(handleChatAreaTap))
        dismissTap.cancelsTouchesInView = false
        dismissTap.delegate = self
        tableView.addGestureRecognizer(dismissTap)

        tableView.contentInset = UIEdgeInsets(top: 28, left: 0, bottom: 6, right: 0)
        tableView.scrollIndicatorInsets = UIEdgeInsets(top: 28, left: 0, bottom: 6, right: 0)
        view.addSubview(tableView)
    }

    @objc private func handleChatAreaTap() {
        if Theme.keyboardMode == .system && textView.isFirstResponder {
            view.endEditing(true)
        }
    }

    private func setupComposer() {
        contextBarView.backgroundColor = Theme.cardBackground
        contextBarView.layer.cornerRadius = 18
        contextBarView.clipsToBounds = true
        contextBarView.translatesAutoresizingMaskIntoConstraints = false

        let accentStrip = UIView()
        accentStrip.backgroundColor = Theme.waTealGreen
        accentStrip.translatesAutoresizingMaskIntoConstraints = false

        contextLabel.font = UIFont.systemFont(ofSize: 12.5)
        contextLabel.textColor = Theme.primaryText
        contextLabel.numberOfLines = 2
        contextLabel.translatesAutoresizingMaskIntoConstraints = false

        contextCloseButton.setImage(IconFactory.close(size: 14, color: Theme.secondaryText), for: .normal)
        contextCloseButton.tintColor = Theme.secondaryText
        contextCloseButton.addTarget(self, action: #selector(clearContextTarget), for: .touchUpInside)
        contextCloseButton.translatesAutoresizingMaskIntoConstraints = false

        contextBarView.addSubview(accentStrip)
        contextBarView.addSubview(contextLabel)
        contextBarView.addSubview(contextCloseButton)

        recordingBarView.backgroundColor = Theme.recordingBarBackground
        recordingBarView.layer.cornerRadius = 18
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
        textView.textContainerInset = UIEdgeInsets(top: 11, left: 6, bottom: 9, right: 6)
        textView.isScrollEnabled = false
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.inputAssistantItem.leadingBarButtonGroups = []
        textView.inputAssistantItem.trailingBarButtonGroups = []
        if Theme.keyboardMode != .system {
            // Gunakan view kosong sebagai inputView agar keyboard sistem/Gboard tidak menutupi CustomKeyboardView yang selalu tampil di bawah
            textView.inputView = UIView(frame: .zero)
        }
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false

        actionButton.backgroundColor = Theme.waTealGreen
        actionButton.tintColor = .white
        actionButton.layer.cornerRadius = 20
        actionButton.addTarget(self, action: #selector(handleActionButtonTap), for: .touchUpInside)
        actionButton.translatesAutoresizingMaskIntoConstraints = false

        composerPillView.addSubview(attachButton)
        composerPillView.addSubview(textView)

        inlineRecView.isHidden = true
        inlineRecView.translatesAutoresizingMaskIntoConstraints = false
        inlineRecDot.backgroundColor = UIColor(red: 255/255, green: 105/255, blue: 112/255, alpha: 1)
        inlineRecDot.layer.cornerRadius = 4.5
        inlineRecDot.translatesAutoresizingMaskIntoConstraints = false
        inlineRecTimeLabel.text = "0:00"
        inlineRecTimeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .medium)
        inlineRecTimeLabel.textColor = Theme.primaryText
        inlineRecTimeLabel.translatesAutoresizingMaskIntoConstraints = false
        inlineRecWaveStack.axis = .horizontal
        inlineRecWaveStack.spacing = 2.5
        inlineRecWaveStack.alignment = .center
        inlineRecWaveStack.distribution = .equalSpacing
        inlineRecWaveStack.translatesAutoresizingMaskIntoConstraints = false
        for _ in 0..<22 {
            let bar = UIView()
            bar.backgroundColor = Theme.secondaryText.withAlphaComponent(0.7)
            bar.layer.cornerRadius = 1.25
            bar.translatesAutoresizingMaskIntoConstraints = false
            bar.widthAnchor.constraint(equalToConstant: 2.5).isActive = true
            let h = bar.heightAnchor.constraint(equalToConstant: 5)
            h.identifier = "waveH"
            h.isActive = true
            inlineRecWaveBars.append(bar)
            inlineRecWaveStack.addArrangedSubview(bar)
        }
        inlineRecView.addSubview(inlineRecDot)
        inlineRecView.addSubview(inlineRecTimeLabel)
        inlineRecView.addSubview(inlineRecWaveStack)
        composerPillView.addSubview(inlineRecView)
        NSLayoutConstraint.activate([
            inlineRecView.leadingAnchor.constraint(equalTo: attachButton.trailingAnchor, constant: 6),
            inlineRecView.trailingAnchor.constraint(equalTo: composerPillView.trailingAnchor, constant: -12),
            inlineRecView.centerYAnchor.constraint(equalTo: composerPillView.centerYAnchor),
            inlineRecView.heightAnchor.constraint(equalToConstant: 28),

            inlineRecDot.leadingAnchor.constraint(equalTo: inlineRecView.leadingAnchor),
            inlineRecDot.centerYAnchor.constraint(equalTo: inlineRecView.centerYAnchor),
            inlineRecDot.widthAnchor.constraint(equalToConstant: 9),
            inlineRecDot.heightAnchor.constraint(equalToConstant: 9),

            inlineRecTimeLabel.leadingAnchor.constraint(equalTo: inlineRecDot.trailingAnchor, constant: 8),
            inlineRecTimeLabel.centerYAnchor.constraint(equalTo: inlineRecView.centerYAnchor),
            inlineRecTimeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36),

            inlineRecWaveStack.leadingAnchor.constraint(equalTo: inlineRecTimeLabel.trailingAnchor, constant: 8),
            inlineRecWaveStack.trailingAnchor.constraint(lessThanOrEqualTo: inlineRecView.trailingAnchor),
            inlineRecWaveStack.centerYAnchor.constraint(equalTo: inlineRecView.centerYAnchor),
            inlineRecWaveStack.heightAnchor.constraint(equalToConstant: 22)
        ])

        placeholderLabel.text = "Ketik pesan"
        placeholderLabel.font = UIFont.systemFont(ofSize: 15)
        placeholderLabel.textColor = Theme.secondaryText
        placeholderLabel.isUserInteractionEnabled = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        textView.addSubview(placeholderLabel)
        NSLayoutConstraint.activate([
            placeholderLabel.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 10),
            placeholderLabel.centerYAnchor.constraint(equalTo: textView.centerYAnchor)
        ])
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
            tableView.topAnchor.constraint(equalTo: view.topAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: contextBarView.topAnchor),

            contextBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            contextBarView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -8),
            contextBarView.bottomAnchor.constraint(equalTo: recordingBarView.topAnchor, constant: -4),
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

            recordingBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            recordingBarView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -8),
            recordingBarView.bottomAnchor.constraint(equalTo: composerContainer.topAnchor, constant: -4),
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

    private func setupFloatingDatePill() {
        floatingDateContainer.backgroundColor = Theme.dayPillBackground
        floatingDateContainer.layer.cornerRadius = 11
        floatingDateContainer.layer.shadowColor = UIColor.black.cgColor
        floatingDateContainer.layer.shadowOpacity = 0.09
        floatingDateContainer.layer.shadowOffset = CGSize(width: 0, height: 1)
        floatingDateContainer.layer.shadowRadius = 3
        floatingDateContainer.isUserInteractionEnabled = false
        floatingDateContainer.alpha = 0
        floatingDateContainer.isHidden = true
        floatingDateContainer.translatesAutoresizingMaskIntoConstraints = false

        floatingDateLabel.font = UIFont.boldSystemFont(ofSize: 11.5)
        floatingDateLabel.textColor = Theme.secondaryText
        floatingDateLabel.textAlignment = .center
        floatingDateLabel.translatesAutoresizingMaskIntoConstraints = false

        floatingDateContainer.addSubview(floatingDateLabel)
        view.addSubview(floatingDateContainer)

        NSLayoutConstraint.activate([
            floatingDateContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 28),
            floatingDateContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            floatingDateContainer.heightAnchor.constraint(equalToConstant: 24),

            floatingDateLabel.leadingAnchor.constraint(equalTo: floatingDateContainer.leadingAnchor, constant: 12),
            floatingDateLabel.trailingAnchor.constraint(equalTo: floatingDateContainer.trailingAnchor, constant: -12),
            floatingDateLabel.centerYAnchor.constraint(equalTo: floatingDateContainer.centerYAnchor)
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

        scrollUnreadBadgeLabel.backgroundColor = Theme.waAccentGreen
        scrollUnreadBadgeLabel.textColor = .white
        scrollUnreadBadgeLabel.font = UIFont.boldSystemFont(ofSize: 10.5)
        scrollUnreadBadgeLabel.textAlignment = .center
        scrollUnreadBadgeLabel.layer.cornerRadius = 9
        scrollUnreadBadgeLabel.clipsToBounds = true
        scrollUnreadBadgeLabel.isHidden = true
        scrollUnreadBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollUnreadBadgeLabel)

        NSLayoutConstraint.activate([
            scrollToBottomButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            scrollToBottomButton.bottomAnchor.constraint(equalTo: contextBarView.topAnchor, constant: -12),
            scrollToBottomButton.widthAnchor.constraint(equalToConstant: 38),
            scrollToBottomButton.heightAnchor.constraint(equalToConstant: 38),

            scrollUnreadBadgeLabel.centerXAnchor.constraint(equalTo: scrollToBottomButton.trailingAnchor, constant: -4),
            scrollUnreadBadgeLabel.centerYAnchor.constraint(equalTo: scrollToBottomButton.topAnchor, constant: 4),
            scrollUnreadBadgeLabel.heightAnchor.constraint(equalToConstant: 18),
            scrollUnreadBadgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 18)
        ])
    }

    private func updateScrollUnreadBadge() {
        if unreadIncomingWhileScrolledUp > 0 && !scrollToBottomButton.isHidden {
            scrollUnreadBadgeLabel.text = unreadIncomingWhileScrolledUp > 99 ? "99+" : " \(unreadIncomingWhileScrolledUp) "
            scrollUnreadBadgeLabel.isHidden = false
            view.bringSubviewToFront(scrollUnreadBadgeLabel)
        } else {
            scrollUnreadBadgeLabel.isHidden = true
        }
    }

    @objc private func handleScrollToBottomTap() {
        unreadIncomingWhileScrolledUp = 0
        updateScrollUnreadBadge()
        guard !events.isEmpty else { return }
        tableView.layoutIfNeeded()
        let lastRow = events.count - 1
        if tableView.numberOfRows(inSection: 0) > lastRow {
            tableView.scrollToRow(at: IndexPath(row: lastRow, section: 0), at: .bottom, animated: true)
        } else {
            scrollToBottom(animated: true)
        }
    }

    private func updateActionButtonAppearance() {
        let hasText = !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        placeholderLabel.isHidden = !(textView.text ?? "").isEmpty
        placeholderLabel.textColor = Theme.secondaryText
        KeyboardShellViewController.shared?.keyboardView.setHasText(hasText)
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
            guard let self = self else { return }
            // Use batch update untuk smooth animation tanpa flicker
            UIView.setAnimationsEnabled(false)
            self.tableView.beginUpdates()
            self.tableView.reloadSections([0], with: .none)
            self.tableView.endUpdates()
            UIView.setAnimationsEnabled(true)
        }
        reloadWorkItem = item
        // Reduce debounce dari 0.12s ke 0.06s untuk instant feel
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06, execute: item)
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
            self?.scheduleDecryptRetryIfNeeded()
        }
    }

    @objc private func handleKeysRestored() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.retryDecryptingCurrentEvents(force: true)
            let rowCount = self.tableView.numberOfRows(inSection: 0)
            let validPaths = self.events.enumerated().compactMap { idx, ev -> IndexPath? in
                guard ev.eventType == .roomEncrypted || ev.clear != nil else { return nil }
                guard idx < rowCount else { return nil }
                return IndexPath(row: idx, section: 0)
            }
            guard !validPaths.isEmpty else { return }
            UIView.performWithoutAnimation {
                self.tableView.reloadRows(at: validPaths, with: .none)
            }
        }
    }

    // MARK: - Matrix Timeline & Aggregations

    private func reloadTimelineFromStart() {
        events.removeAll()
        eventIds.removeAll()
        eventsById.removeAll()
        if let listener = timelineListener as? MXEventListener {
            liveTimeline?.remove(listener)
        }
        timelineListener = nil
        setupTimeline()
    }

    private func setupTimeline() {
        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)
        MatrixService.shared.restoreSavedKeyBackupIfNeeded()

        // Muat dulu pesan terbaru yang sudah tersimpan di store lokal agar cepat tampil tanpa lag
        if let enumerator = room.enumeratorForStoredMessages {
            var scanned = 0
            while scanned < 80 && events.count < 24, let event = enumerator.nextEvent {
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
            rebuildEventsIndex()
            tableView.reloadData()
            applyInitialScrollPosition()
            prewarmLinkPreviews(for: Array(events.suffix(12)))
            DispatchQueue.main.async { [weak self] in
                self?.retryDecryptingCurrentEvents(force: true)
            }
        }

        room.liveTimeline { [weak self] timeline in
            guard let self = self, let timeline = timeline else { return }
            self.liveTimeline = timeline
            self.roomState = timeline.state
            MatrixService.shared.cacheRoomState(timeline.state, forRoomId: self.room.roomId)
            timeline.resetPagination()

            self.timelineListener = timeline.listenToEvents([.roomMessage, .roomEncrypted, .roomRedaction, .custom(kMXEventTypeStringSticker)]) { [weak self] event, direction, state in
                DispatchQueue.main.async {
                    self?.handleTimelineEvent(event, direction: direction, state: state)
                }
            }

            let needMoreForReadMarker = self.initialUnreadCount > 0 && self.initialUnreadCount >= self.events.count
            if self.events.count < 16 || needMoreForReadMarker {
                self.paginateBackwards(count: 35, scrollToBottomOnFinish: self.events.isEmpty || needMoreForReadMarker, isInitialPagination: true)
            } else {
                let canMore = timeline.canPaginate(.backwards)
                self.loadOlderButton.setTitle(canMore ? "Muat pesan sebelumnya" : "Awal obrolan", for: .normal)
                self.loadOlderButton.isEnabled = canMore
                self.refreshReadReceipts()
                self.retryDecryptingCurrentEvents(force: true)
            }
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
            eventsById[id] = event
        }
    }

    private func rebuildEventsIndex() {
        var map: [String: MXEvent] = [:]
        map.reserveCapacity(events.count)
        for ev in events {
            if let id = ev.eventId {
                map[id] = ev
            }
        }
        eventsById = map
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
            let preEditEvent = events[idx]
            if preservedReplyByEventId[targetId] == nil, let existingReply = buildReplyInfo(for: preEditEvent) {
                preservedReplyByEventId[targetId] = existingReply
            }
            if let edited = preEditEvent.editedEvent(fromReplacementEvent: replaceEvent) {
                events[idx] = edited
                if let eid = edited.eventId {
                    eventsById[eid] = edited
                }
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
            if let redactedId = event.redacts {
                MatrixService.shared.markEventLocallyDeleted(redactedId)
                removeEventFromTimeline(withId: redactedId, animated: !isPaginating)
            }
            return
        }

        if event.isEdit() {
            applyEditReplacement(event)
            return
        }

        guard isDisplayableMessage(event) else { return }

        if let body = event.content?["body"] as? String,
           let url = LinkPreviewService.shared.firstURL(in: body) {
            LinkPreviewService.shared.fetchMetadata(for: url) { _ in }
        }

        if event.eventType == .roomEncrypted && event.clear == nil {
            scheduleDecryptRetryIfNeeded()
        }

        let incomingTxId = event.unsignedData?.transactionId
        if let existingIdx = events.firstIndex(where: {
            $0 === event ||
            (event.eventId != nil && $0.eventId == event.eventId) ||
            (incomingTxId != nil && $0.eventId == incomingTxId)
        }) {
            let existing = events[existingIdx]
            let existingIsDecrypted = existing.eventType != .roomEncrypted || existing.clear != nil
            let incomingIsUndecrypted = event.eventType == .roomEncrypted && event.clear == nil
            if existingIsDecrypted && incomingIsUndecrypted {
                return
            }
            events[existingIdx] = event
            if let id = event.eventId {
                eventIds.insert(id)
                eventsById[id] = event
            }
            if !isPaginating {
                if existingIdx < tableView.numberOfRows(inSection: 0) {
                    tableView.reloadRows(at: [IndexPath(row: existingIdx, section: 0)], with: .none)
                } else {
                    tableView.reloadData()
                }
            }
            return
        }

        if let id = event.eventId {
            eventIds.insert(id)
            eventsById[id] = event
        }

        let prevCount = events.count
        let lastTs = events.last?.originServerTs ?? 0
        if direction == .backwards {
            events.insert(event, at: 0)
            if !isPaginating {
                events.sort { $0.originServerTs < $1.originServerTs }
                tableView.reloadData()
            }
        } else {
            events.append(event)
            room.markAllAsRead()
            if !isPaginating {
                // Debounce reload untuk prevent spam
                reloadWorkItem?.cancel()
                reloadWorkItem = DispatchWorkItem { [weak self] in
                    guard let self = self else { return }
                    if event.originServerTs >= lastTs && self.tableView.window != nil && self.tableView.numberOfRows(inSection: 0) == prevCount {
                        self.tableView.insertRows(at: [IndexPath(row: self.events.count - 1, section: 0)], with: .bottom)
                    } else {
                        self.events.sort { $0.originServerTs < $1.originServerTs }
                        UIView.performWithoutAnimation {
                self.tableView.reloadData()
                self.tableView.layoutIfNeeded()
            }
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: reloadWorkItem!)
            }
        }

        if direction == .forwards && !isPaginating {
            refreshReadReceipts()
            let myId = MatrixService.shared.session?.myUserId?.lowercased()
            let isIncoming = (event.sender?.lowercased() != myId)
            if !scrollToBottomButton.isHidden && isIncoming {
                unreadIncomingWhileScrolledUp += 1
                updateScrollUnreadBadge()
            } else {
                scrollToBottom(animated: true)
            }
        }
    }

    private func isDisplayableMessage(_ event: MXEvent) -> Bool {
        if event.isRedactedEvent() || MatrixService.shared.isEventLocallyDeleted(event.eventId) {
            return false
        }
        // Terima roomMessage, m.sticker, maupun roomEncrypted (termasuk yang masih menunggu dekripsi)
        return event.eventType == .roomMessage
            || event.eventType == .roomEncrypted
            || event.type == kMXEventTypeStringSticker
    }

    private func removeEventFromTimeline(withId eventId: String, animated: Bool) {
        eventsById.removeValue(forKey: eventId)
        eventIds.remove(eventId)
        guard let idx = events.firstIndex(where: { $0.eventId == eventId }) else { return }
        events.remove(at: idx)
        guard !isPaginating else { return }
        if idx < tableView.numberOfRows(inSection: 0) {
            tableView.deleteRows(at: [IndexPath(row: idx, section: 0)], with: animated ? .fade : .none)
        } else {
            tableView.reloadData()
        }
    }

    private func prewarmLinkPreviews(for targetEvents: [MXEvent]) {
        var count = 0
        for ev in targetEvents.reversed() {
            guard let body = ev.content?["body"] as? String,
                  let url = LinkPreviewService.shared.firstURL(in: body) else { continue }
            LinkPreviewService.shared.fetchMetadata(for: url) { _ in }
            count += 1
            if count >= 8 { break }
        }
    }

    @objc private func handleLoadOlder() {
        paginateBackwards(count: 35, scrollToBottomOnFinish: false)
    }

    private func maybeAutoPaginateIfAtTop(_ scrollView: UIScrollView) {
        let threshold = -scrollView.adjustedContentInset.top + 8
        guard scrollView.contentOffset.y <= threshold,
              !isPaginating,
              liveTimeline?.canPaginate(.backwards) == true else { return }
        paginateBackwards(count: 30, scrollToBottomOnFinish: false)
    }

    private func paginateBackwards(count: UInt, scrollToBottomOnFinish: Bool, isInitialPagination: Bool = false) {
        guard !isPaginating, let timeline = liveTimeline else { return }
        guard timeline.canPaginate(.backwards) else {
            loadOlderButton.setTitle("Awal obrolan", for: .normal)
            loadOlderButton.isEnabled = false
            if isInitialPagination {
                applyInitialScrollPosition()
            }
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
                self.events.sort { $0.originServerTs < $1.originServerTs }
                self.rebuildEventsIndex()
                UIView.performWithoutAnimation {
                self.tableView.reloadData()
                self.tableView.layoutIfNeeded()
            }
                self.refreshReadReceipts()
                self.retryDecryptingCurrentEvents()
                self.prewarmLinkPreviews(for: Array(self.events.suffix(10)))
                if isInitialPagination {
                    self.applyInitialScrollPosition()
                } else if scrollToBottomOnFinish {
                    self.scrollToBottom(animated: false)
                } else {
                    self.tableView.layoutIfNeeded()
                    let newHeight = self.tableView.contentSize.height
                    let delta = newHeight - previousHeight
                    if delta > 0 {
                        self.tableView.contentOffset.y = self.clampedContentOffsetY(self.tableView.contentOffset.y + delta)
                    }
                }
            }
        }
    }

    private func applyInitialScrollPosition() {
        guard !events.isEmpty else {
            revealTableViewSmoothly()
            room.markAllAsRead()
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tableView.layoutIfNeeded()

        if initialUnreadCount <= 0 {
            let lastRow = events.count - 1
            if tableView.numberOfRows(inSection: 0) > lastRow {
                tableView.scrollToRow(at: IndexPath(row: lastRow, section: 0), at: .bottom, animated: false)
                tableView.layoutIfNeeded()
                tableView.scrollToRow(at: IndexPath(row: lastRow, section: 0), at: .bottom, animated: false)
            }
        } else {
            var targetIdx: Int?
            if let markerId = initialReadMarkerEventId {
                targetIdx = events.firstIndex(where: { $0.eventId == markerId })
            }
            let fallbackIdx = max(0, events.count - 1 - min(initialUnreadCount, events.count - 1))
            let row = min(max(0, targetIdx ?? fallbackIdx), events.count - 1)
            tableView.scrollToRow(at: IndexPath(row: row, section: 0), at: .top, animated: false)
            tableView.layoutIfNeeded()
            tableView.setContentOffset(CGPoint(x: 0, y: clampedContentOffsetY(tableView.contentOffset.y)), animated: false)
        }
        CATransaction.commit()

        hasAppliedInitialScroll = true
        revealTableViewSmoothly()
        room.markAllAsRead()
    }

    private func revealTableViewSmoothly() {
        guard tableView.alpha < 1 else { return }
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) {
            self.tableView.alpha = 1
        }
    }

    private func clampedContentOffsetY(_ y: CGFloat) -> CGFloat {
        let minY = -tableView.adjustedContentInset.top
        let maxY = max(minY, tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
        return min(max(y, minY), maxY)
    }

    private func retryDecryptingCurrentEvents(force: Bool = false) {
        let hasUndecrypted = events.contains { $0.eventType == .roomEncrypted && $0.clear == nil }
        guard hasUndecrypted else { return }
        let now = Date()
        if !force, now.timeIntervalSince(lastDecryptRetryAt) < 2.0 { return }
        lastDecryptRetryAt = now
        MatrixService.shared.retryDecrypting(events: events, in: room, timelineId: liveTimeline?.timelineId) { [weak self] in
            DispatchQueue.main.async {
                self?.scheduleTableReload()
            }
        }
    }

    private func scheduleDecryptRetryIfNeeded() {
        let hasUndecrypted = events.contains { $0.eventType == .roomEncrypted && $0.clear == nil }
        guard hasUndecrypted else { return }
        decryptRetryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.retryDecryptingCurrentEvents()
        }
        decryptRetryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: item)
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
        DispatchQueue.main.async { [weak self] in
            guard let self = self, !self.events.isEmpty else { return }
            self.view.layoutIfNeeded()
            self.tableView.layoutIfNeeded()
            let maxY = max(
                -self.tableView.contentInset.top,
                self.tableView.contentSize.height - self.tableView.bounds.height + self.tableView.contentInset.bottom
            )
            if animated {
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                    self.tableView.contentOffset = CGPoint(x: 0, y: maxY)
                }
            } else {
                self.tableView.contentOffset = CGPoint(x: 0, y: maxY)
            }
        }
    }

    // MARK: - Actions (Kirim Teks, Edit, Balas, Voice Note, Foto/Video)

    @objc private func handleActionButtonTap() {
        if isRecordingVoice {
            stopAndSendRecording()
            return
        }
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
                eventsById[id] = event
                pendingBubbleAnimEventIds.insert(id)
            }
            let prevCount = events.count
            let lastTs = events.last?.originServerTs ?? 0
            events.append(event)
            UIView.performWithoutAnimation {
                if event.originServerTs >= lastTs && tableView.window != nil && tableView.numberOfRows(inSection: 0) == prevCount {
                    tableView.insertRows(at: [IndexPath(row: events.count - 1, section: 0)], with: .none)
                } else {
                    events.sort { $0.originServerTs < $1.originServerTs }
                    tableView.reloadData()
                }
                tableView.layoutIfNeeded()
            }
            scrollToBottom(animated: true)
        }
    }

    private func handleSendCompletion(localEcho: MXEvent?, initialEchoId: String? = nil, response: MXResponse<String?>) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if let newId = localEcho?.eventId, let echo = localEcho {
                self.eventIds.insert(newId)
                self.eventsById[newId] = echo
                MatrixService.shared.promoteOutgoingCache(from: initialEchoId, to: newId)
            }
            UIView.performWithoutAnimation {
                self.tableView.reloadData()
                self.tableView.layoutIfNeeded()
            }
            switch response {
            case .success(let serverEventId):
                MatrixService.shared.recordOutgoingLastMessage(event: localEcho, serverEventId: serverEventId, in: self.room.roomId)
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
        UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0.4, options: [.curveEaseOut]) {
            self.view.layoutIfNeeded()
        }
    }

    private func setReplyTarget(_ event: MXEvent) {
        editTargetEvent = nil
        replyTargetEvent = event
        let senderName = displaySenderName(for: event.sender)
        let rawBody = (event.content?["body"] as? String) ?? "Pesan"
        let cleanBody = ChatRoomMessageHelper.stripReplyFallback(from: rawBody)
        contextLabel.text = "Balas \(senderName): \(cleanBody)"
        contextBarHeightConstraint?.constant = 48
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.5, options: [.curveEaseOut]) {
            self.view.layoutIfNeeded()
        }
        textView.becomeFirstResponder()
    }

    private func setEditTarget(_ event: MXEvent) {
        replyTargetEvent = nil
        editTargetEvent = event
        if let eid = event.eventId, preservedReplyByEventId[eid] == nil, let replyInfo = buildReplyInfo(for: event) {
            preservedReplyByEventId[eid] = replyInfo
        }
        let rawBody = (event.content?["body"] as? String) ?? ""
        let cleanBody = ChatRoomMessageHelper.stripReplyFallback(from: rawBody)
        contextLabel.text = "Mengedit pesan"
        contextBarHeightConstraint?.constant = 44
        textView.text = cleanBody
        updateTextViewHeight()
        updateActionButtonAppearance()
        UIView.animate(withDuration: 0.24, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0.5, options: [.curveEaseOut]) {
            self.view.layoutIfNeeded()
        }
        textView.becomeFirstResponder()
    }

    // MARK: - Rekam & Putar Voice Note

    private func startVoiceRecording() {
        let audioSession = AVAudioSession.sharedInstance()
        switch audioSession.recordPermission {
        case .granted:
            beginRecorderSession()
        case .denied:
            showAlert(title: "Izin Mikrofon", message: "Aktifkan izin mikrofon di Pengaturan iPhone untuk merekam pesan suara.")
        case .undetermined:
            audioSession.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.beginRecorderSession()
                    } else {
                        self?.showAlert(title: "Izin Mikrofon", message: "Aktifkan izin mikrofon di Pengaturan iPhone untuk merekam pesan suara.")
                    }
                }
            }
        @unknown default:
            audioSession.requestRecordPermission { [weak self] granted in
                DispatchQueue.main.async {
                    if granted {
                        self?.beginRecorderSession()
                    }
                }
            }
        }
    }

    private func beginRecorderSession() {
        audioPlayer?.stop()
        playingEventId = nil
        view.endEditing(true)

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            showAlert(title: "Gagal Rekam", message: error.localizedDescription)
            return
        }

        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("vn_\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: Float64(44100.0),
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]

        do {
            let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.prepareToRecord(), recorder.record() else {
                showAlert(title: "Gagal Rekam", message: "Mikrofon tidak dapat memulai perekaman.")
                return
            }
            audioRecorder = recorder
            recordingFileURL = fileURL
            recordingStartDate = Date()

            setInlineRecordingUI(active: true)

            recordingTimer?.invalidate()
            recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.14, repeats: true) { [weak self] _ in
                guard let self = self, let start = self.recordingStartDate, let rec = self.audioRecorder else { return }
                let secs = Int(Date().timeIntervalSince(start))
                self.inlineRecTimeLabel.text = String(format: "%d:%02d", secs / 60, secs % 60)
                rec.updateMeters()
                let power = rec.averagePower(forChannel: 0) // -160...0 dB
                let norm = max(0.12, min(1.0, CGFloat((power + 50) / 50)))
                let h = 4 + norm * 16
                if let bar = self.inlineRecWaveBars.first {
                    self.inlineRecWaveBars.removeFirst()
                    self.inlineRecWaveBars.append(bar)
                    self.inlineRecWaveStack.removeArrangedSubview(bar)
                    self.inlineRecWaveStack.addArrangedSubview(bar)
                    bar.constraints.first(where: { $0.identifier == "waveH" })?.constant = h
                }
            }
        } catch {
            showAlert(title: "Gagal Rekam", message: error.localizedDescription)
        }
    }

    private func setInlineRecordingUI(active: Bool) {
        textView.isHidden = active
        placeholderLabel.isHidden = active || !(textView.text ?? "").isEmpty
        inlineRecView.isHidden = !active
        inlineRecTimeLabel.textColor = Theme.primaryText
        if active {
            inlineRecTimeLabel.text = "0:00"
            attachButton.setImage(IconFactory.trash(size: 19, color: Theme.primaryText), for: .normal)
            attachButton.tintColor = Theme.primaryText
            actionButton.setImage(IconFactory.send(size: 20, color: .white), for: .normal)
        } else {
            attachButton.setImage(IconFactory.plus(size: 22, color: Theme.secondaryText), for: .normal)
            attachButton.tintColor = Theme.secondaryText
            updateActionButtonAppearance()
        }
    }

    @objc private func cancelRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if let url = recordingFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingFileURL = nil
        setInlineRecordingUI(active: false)
    }

    @objc private func stopAndSendRecording() {
        recordingTimer?.invalidate()
        recordingTimer = nil
        audioRecorder?.stop()
        audioRecorder = nil

        setInlineRecordingUI(active: false)

        guard let url = recordingFileURL else { return }
        recordingFileURL = nil

        let fileSize = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
        guard FileManager.default.fileExists(atPath: url.path), fileSize > 0 else {
            showAlert(title: "Gagal Rekam", message: "Rekaman suara terlalu singkat atau kosong.")
            return
        }

        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)

        var localEcho: MXEvent?
        var initialEchoId: String?
        // Salin VN keluar ke caches agar tetap bisa diputar setelah server mengganti eventId
        let cachesDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let persistentURL = cachesDir.appendingPathComponent("vn_out_\(UUID().uuidString).m4a")
        let sendURL: URL
        if (try? FileManager.default.copyItem(at: url, to: persistentURL)) != nil {
            sendURL = persistentURL
        } else {
            sendURL = url
        }
        room.sendAudioFile(
            localURL: sendURL,
            mimeType: "audio/mp4",
            threadId: nil,
            localEcho: &localEcho
        ) { [weak self] response in
            if case .success(let serverEventId) = response, let sid = serverEventId, !sid.isEmpty {
                MatrixService.shared.cacheOutgoingMediaURL(sendURL, forEventId: sid)
            }
            self?.handleSendCompletion(localEcho: localEcho, initialEchoId: initialEchoId, response: response)
        }
        initialEchoId = localEcho?.eventId
        MatrixService.shared.cacheOutgoingMediaURL(sendURL, forEventId: initialEchoId)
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
                UIView.performWithoutAnimation {
                self.tableView.reloadData()
                self.tableView.layoutIfNeeded()
            }
            } catch {
                self.showAlert(title: "Gagal Putar Audio", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Putar & Kirim Foto / Video

    @objc private func handleAttach() {
        if isRecordingVoice {
            cancelRecording()
            return
        }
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
        view.endEditing(true)
        guard UIImagePickerController.isSourceTypeAvailable(source) else {
            showAlert(title: "Tidak Tersedia", message: "Sumber media ini tidak tersedia di perangkat.")
            return
        }

        if source == .camera {
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            switch status {
            case .authorized:
                presentMediaPicker(source: source)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                    DispatchQueue.main.async {
                        if granted {
                            self?.presentMediaPicker(source: source)
                        } else {
                            self?.showAlert(title: "Izin Kamera", message: "Aktifkan izin Kamera di Pengaturan iPhone untuk mengambil foto atau video.")
                        }
                    }
                }
            case .denied, .restricted:
                showAlert(title: "Izin Kamera", message: "Aktifkan izin Kamera di Pengaturan iPhone untuk mengambil foto atau video.")
            @unknown default:
                presentMediaPicker(source: source)
            }
            return
        }

        presentMediaPicker(source: source)
    }

    private func presentMediaPicker(source: UIImagePickerController.SourceType) {
        let picker = UIImagePickerController()
        picker.sourceType = source
        let desired = [kUTTypeImage as String, kUTTypeMovie as String]
        let available = UIImagePickerController.availableMediaTypes(for: source) ?? [kUTTypeImage as String]
        let supported = desired.filter { available.contains($0) }
        picker.mediaTypes = supported.isEmpty ? [kUTTypeImage as String] : supported
        if picker.mediaTypes.contains(kUTTypeMovie as String) {
            picker.videoQuality = .typeMedium
        }
        picker.delegate = self
        present(picker, animated: true)
    }

    private func sendPickedImage(_ rawImage: UIImage) {
        let image = normalizeCameraImage(rawImage, maxDimension: 1600)
        let thumb = normalizeCameraImage(rawImage, maxDimension: 240)
        guard let data = image.jpegData(compressionQuality: 0.80) else { return }
        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)
        var localEcho: MXEvent?
        var initialEchoId: String?
        room.sendImage(
            data: data,
            size: image.size,
            mimeType: "image/jpeg",
            thumbnail: thumb,
            blurhash: nil,
            threadId: nil,
            localEcho: &localEcho
        ) { [weak self] response in
            self?.handleSendCompletion(localEcho: localEcho, initialEchoId: initialEchoId, response: response)
        }
        initialEchoId = localEcho?.eventId
        MatrixService.shared.cacheOutgoingImage(image, forEventId: initialEchoId)
        appendLocalEcho(localEcho)
    }

    private func normalizeCameraImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let origSize = image.size
        let maxSide = max(origSize.width, origSize.height)
        let scale = maxSide > maxDimension ? (maxDimension / maxSide) : 1.0
        let targetSize = CGSize(width: floor(origSize.width * scale), height: floor(origSize.height * scale))
        if image.imageOrientation == .up && scale == 1.0 {
            return image
        }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func sendPickedVideo(at copiedURL: URL) {
        MatrixService.shared.configureUnverifiedDevicePolicy(for: room)
        let thumb = generateVideoThumbnail(url: copiedURL) ?? fallbackVideoThumbnail()
        let mp4URL = FileManager.default.temporaryDirectory.appendingPathComponent("vid_out_\(UUID().uuidString).mp4")
        let asset = AVAsset(url: copiedURL)

        if let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetMediumQuality),
           exporter.supportedFileTypes.contains(.mp4) {
            exporter.outputURL = mp4URL
            exporter.outputFileType = .mp4
            exporter.shouldOptimizeForNetworkUse = true
            exporter.exportAsynchronously { [weak self] in
                DispatchQueue.main.async {
                    let finalURL = (exporter.status == .completed && FileManager.default.fileExists(atPath: mp4URL.path)) ? mp4URL : copiedURL
                    self?.dispatchSendVideo(url: finalURL, thumb: thumb)
                }
            }
        } else {
            dispatchSendVideo(url: copiedURL, thumb: thumb)
        }
    }

    private func dispatchSendVideo(url: URL, thumb: UIImage) {
        var localEcho: MXEvent?
        var initialEchoId: String?
        room.sendVideo(localURL: url, thumbnail: thumb, threadId: nil, localEcho: &localEcho) { [weak self] response in
            self?.handleSendCompletion(localEcho: localEcho, initialEchoId: initialEchoId, response: response)
        }
        initialEchoId = localEcho?.eventId
        MatrixService.shared.cacheOutgoingMediaURL(url, forEventId: initialEchoId)
        MatrixService.shared.cacheOutgoingImage(thumb, forEventId: initialEchoId)
        appendLocalEcho(localEcho)
    }

    private func fallbackVideoThumbnail() -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 120))
        return renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 160, height: 120))
        }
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
            // Salin ke NSTemporaryDirectory() berekstensi .mp4 agar bisa dibersihkan setelah selesai diputar
            let tempURL = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("play_\(UUID().uuidString).mp4")
            let playURL: URL
            if (try? FileManager.default.copyItem(at: url, to: tempURL)) != nil {
                playURL = tempURL
            } else {
                playURL = url
            }

            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let item = AVPlayerItem(url: playURL)
            let player = AVPlayer(playerItem: item)
            let playerVC = AVPlayerViewController()
            playerVC.player = player

            var endObserver: NSObjectProtocol?
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { _ in
                if let obs = endObserver {
                    NotificationCenter.default.removeObserver(obs)
                }
                if playURL == tempURL {
                    MatrixService.shared.cleanupTempVideoFile(at: tempURL)
                }
            }

            self.present(playerVC, animated: true) {
                player.play()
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
            guard let self = self else { return }
            if event.isRedactedEvent() || event.sentState != MXEventSentStateSent || event.isLocalEvent() {
                if event.sentState != MXEventSentStateSent || event.isLocalEvent() {
                    self.room.cancelSendingOperation(eventId)
                    self.room.removePendingLocalEcho(eventId)
                }
                MatrixService.shared.markEventLocallyDeleted(eventId)
                self.removeEventFromTimeline(withId: eventId, animated: true)
                NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                return
            }

            MatrixService.shared.redactEvent(eventId: eventId, inRoom: self.room.roomId, reason: nil) { [weak self] result in
                guard let self = self else { return }
                switch result {
                case .success:
                    MatrixService.shared.markEventLocallyDeleted(eventId)
                    self.removeEventFromTimeline(withId: eventId, animated: true)
                    NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                case .failure(let error):
                    let nsErr = error as NSError
                    if nsErr.code == 404 {
                        MatrixService.shared.markEventLocallyDeleted(eventId)
                        self.removeEventFromTimeline(withId: eventId, animated: true)
                        NotificationCenter.default.post(name: .matrixRoomsUpdated, object: nil)
                    } else {
                        self.showAlert(title: "Gagal Hapus", message: error.localizedDescription)
                    }
                }
            }
        })
        present(alert, animated: true)
    }

    private func displaySenderName(for userId: String?) -> String {
        return MatrixService.shared.cleanDisplayName(for: userId, in: room, roomState: roomState)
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
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === navigationController?.interactivePopGestureRecognizer {
            return (navigationController?.viewControllers.count ?? 0) > 1
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === navigationController?.interactivePopGestureRecognizer || otherGestureRecognizer === navigationController?.interactivePopGestureRecognizer {
            return false
        }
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
        let mediaType = info[.mediaType] as? String
        if mediaType == (kUTTypeMovie as String), let videoURL = info[.mediaURL] as? URL {
            let ext = videoURL.pathExtension.isEmpty ? "mov" : videoURL.pathExtension
            let copiedURL = FileManager.default.temporaryDirectory.appendingPathComponent("vid_pick_\(UUID().uuidString).\(ext)")
            try? FileManager.default.copyItem(at: videoURL, to: copiedURL)
            let activeURL = FileManager.default.fileExists(atPath: copiedURL.path) ? copiedURL : videoURL
            picker.dismiss(animated: true) { [weak self] in
                self?.sendPickedVideo(at: activeURL)
            }
        } else if let image = (info[.editedImage] as? UIImage) ?? (info[.originalImage] as? UIImage) {
            picker.dismiss(animated: true) { [weak self] in
                self?.sendPickedImage(image)
            }
        } else {
            picker.dismiss(animated: true)
        }
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
    }
}

extension ChatRoomViewController: UITableViewDataSource, UITableViewDelegate {

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard indexPath.row < events.count, let eid = events[indexPath.row].eventId else { return }
        cachedRowHeights[eid] = cell.bounds.height
        if pendingBubbleAnimEventIds.remove(eid) != nil {
            cell.alpha = 0
            cell.transform = CGAffineTransform(translationX: 0, y: 14).scaledBy(x: 0.95, y: 0.95)
            UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                cell.alpha = 1
                cell.transform = .identity
            }
        }
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        guard indexPath.row < events.count, let eid = events[indexPath.row].eventId else { return 64 }
        return cachedRowHeights[eid] ?? 64
    }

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
        let isGroup = MatrixService.shared.isGroupRoom(room, roomState: roomState)
        let senderName = isOutgoing ? nil : (isGroup ? displaySenderName(for: event.sender) : nil)
        let showGroupSenderAvatar = isGroup && !isOutgoing
        let replyInfo = buildReplyInfo(for: event)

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
            showGroupSenderAvatar: showGroupSenderAvatar,
            roomState: roomState,
            replyInfo: replyInfo,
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
                onReplyTap: { [weak self] targetEventId in
                    self?.scrollToEvent(withId: targetEventId)
                },
                onReactionTap: { [weak self] emoji in
                    self?.toggleReaction(emoji, on: event)
                },
                onSwipeRightReply: { [weak self] in
                    guard !event.isRedactedEvent() else { return }
                    self?.setReplyTarget(event)
                },
                onLongPressSelect: { [weak self] in
                    self?.enterContextualActionMode(for: event, at: indexPath)
                },
                onLayoutNeedsUpdate: { [weak self] in
                    guard let self = self, !self.isPaginating else { return }
                    UIView.performWithoutAnimation {
                        self.tableView.beginUpdates()
                        self.tableView.endUpdates()
                    }
                }
            ),
            viewController: self
        )
        return cell
    }

    private func scrollToEvent(withId targetId: String) {
        guard let idx = events.firstIndex(where: { $0.eventId == targetId }) else { return }
        let ip = IndexPath(row: idx, section: 0)
        tableView.scrollToRow(at: ip, at: .middle, animated: true)
    }

    private func buildReplyInfo(for event: MXEvent) -> ReplyPreviewInfo? {
        guard !event.isRedactedEvent() else { return nil }
        if let relatesTo = event.content?["m.relates_to"] as? [String: Any],
           let inReplyTo = relatesTo["m.in_reply_to"] as? [String: Any],
           let repliedId = inReplyTo["event_id"] as? String {
            let info: ReplyPreviewInfo
            if let target = eventsById[repliedId] ?? events.first(where: { $0.eventId == repliedId }) {
                let sender = displaySenderName(for: target.sender)
                let preview = quotedPreviewText(for: target)
                info = ReplyPreviewInfo(
                    eventId: repliedId,
                    senderName: sender,
                    body: preview,
                    accentColor: Theme.avatarColor(for: target.sender ?? sender)
                )
            } else {
                // Fallback parse dari teks "> <@user:domain> kutipan"
                let rawBody = (event.content?["body"] as? String) ?? ""
                let quoteLines = rawBody.components(separatedBy: .newlines).filter { $0.hasPrefix(">") }
                var sender = "Pesan"
                var snippetLines: [String] = []

                for (idx, line) in quoteLines.enumerated() {
                    var cleaned = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                    if idx == 0, cleaned.hasPrefix("<"), let endBracket = cleaned.firstIndex(of: ">") {
                        let rawSender = String(cleaned[cleaned.index(after: cleaned.startIndex)..<endBracket])
                        sender = displaySenderName(for: rawSender)
                        cleaned = String(cleaned[cleaned.index(after: endBracket)...]).trimmingCharacters(in: .whitespaces)
                    }
                    if !cleaned.isEmpty {
                        snippetLines.append(cleaned)
                    }
                }

                let snippet = snippetLines.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                info = ReplyPreviewInfo(
                    eventId: repliedId,
                    senderName: sender,
                    body: snippet.isEmpty ? "Pesan dibalas" : snippet,
                    accentColor: Theme.avatarColor(for: sender)
                )
            }
            if let eid = event.eventId {
                preservedReplyByEventId[eid] = info
            }
            return info
        }
        if let eid = event.eventId, let saved = preservedReplyByEventId[eid] {
            return saved
        }
        return nil
    }

    private func quotedPreviewText(for event: MXEvent) -> String {
        if event.type == kMXEventTypeStringSticker {
            return "Stiker"
        }
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let body = (content["body"] as? String) ?? ""
        switch msgType {
        case "m.image": return "Foto"
        case "m.video": return "Video"
        case "m.audio": return "Pesan suara"
        case "m.file": return body.isEmpty ? "Berkas" : "Berkas: \(body)"
        default:
            let stripped = ChatRoomMessageHelper.stripReplyFallback(from: body)
            return stripped.isEmpty ? "Pesan" : stripped
        }
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if !reactionOverlay.isHidden {
            exitContextualActionMode()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        maybeAutoPaginateIfAtTop(scrollView)

        let contentH = scrollView.contentSize.height
        let visibleH = scrollView.bounds.height
        let distanceFromBottom = contentH - (scrollView.contentOffset.y + visibleH)
        let shouldShow = contentH > visibleH && distanceFromBottom > 140
        updateScrollToBottomVisibility(shouldShow)

        if scrollView.isDragging || scrollView.isDecelerating || scrollView.isTracking {
            updateFloatingDatePill()
        }
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            maybeAutoPaginateIfAtTop(scrollView)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        maybeAutoPaginateIfAtTop(scrollView)
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        maybeAutoPaginateIfAtTop(scrollView)
    }

    private func updateFloatingDatePill() {
        guard !events.isEmpty,
              let topRow = tableView.indexPathsForVisibleRows?.min()?.row,
              topRow < events.count else {
            return
        }
        let dateText = Theme.formatDayHeader(events[topRow].originServerTs)
        floatingDateLabel.text = dateText
        floatingDateContainer.layoutIfNeeded()

        if floatingDateContainer.isHidden || floatingDateContainer.alpha < 1 {
            floatingDateContainer.isHidden = false
            view.bringSubviewToFront(floatingDateContainer)
            if !reactionOverlay.isHidden {
                view.bringSubviewToFront(reactionOverlay)
            }
            UIView.animate(withDuration: 0.16) {
                self.floatingDateContainer.alpha = 1
            }
        }

        floatingDateHideWorkItem?.cancel()
        let hideItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            UIView.animate(withDuration: 0.25, animations: {
                self.floatingDateContainer.alpha = 0
            }, completion: { finished in
                if finished && self.floatingDateContainer.alpha == 0 {
                    self.floatingDateContainer.isHidden = true
                }
            })
        }
        floatingDateHideWorkItem = hideItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: hideItem)
    }

    private func updateScrollToBottomVisibility(_ show: Bool) {
        if show && scrollToBottomButton.isHidden {
            scrollToBottomButton.alpha = 0
            scrollToBottomButton.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            scrollToBottomButton.isHidden = false
            view.bringSubviewToFront(scrollToBottomButton)
            updateScrollUnreadBadge()
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.78, initialSpringVelocity: 0.5, options: [.curveEaseOut]) {
                self.scrollToBottomButton.alpha = 1
                self.scrollToBottomButton.transform = .identity
            }
        } else if !show && !scrollToBottomButton.isHidden {
            unreadIncomingWhileScrolledUp = 0
            updateScrollUnreadBadge()
            UIView.animate(withDuration: 0.16, animations: {
                self.scrollToBottomButton.alpha = 0
                self.scrollToBottomButton.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            }, completion: { finished in
                if finished && self.scrollToBottomButton.alpha == 0 {
                    self.scrollToBottomButton.isHidden = true
                    self.scrollToBottomButton.transform = .identity
                }
            })
        }
    }
}

// MARK: - Bubble Pesan Modern ala WhatsApp (Swipe Reply + Long-Press Reaksi)

private struct ReplyPreviewInfo {
    let eventId: String?
    let senderName: String
    let body: String
    let accentColor: UIColor
}

private enum ChatRoomMessageHelper {
    static func stripReplyFallback(from text: String) -> String {
        var lines = text.components(separatedBy: .newlines)
        while let first = lines.first, first.hasPrefix(">") {
            lines.removeFirst()
        }
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        let cleaned = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? text : cleaned
    }

    static func isPureShortEmoji(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 3 else { return false }
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            let isEmojiScalar =
                (v >= 0x1F300 && v <= 0x1FAFF) ||
                (v >= 0x2600 && v <= 0x27BF) ||
                (v >= 0x1F1E6 && v <= 0x1F1FF) ||
                v == 0xFE0F || v == 0x200D
            if !isEmojiScalar {
                return false
            }
        }
        return true
    }

    static func isImageFilename(_ text: String) -> Bool {
        let lower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return true }
        let exts = [".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".heif", ".bmp", ".tiff"]
        if exts.contains(where: { lower.hasSuffix($0) }) && !lower.contains(" ") {
            return true
        }
        if (lower.hasPrefix("ima_") || lower.hasPrefix("img_")) && !lower.contains(" ") {
            return true
        }
        return lower == "image" || lower == "photo" || lower == "foto"
    }
}

private final class LoopingVideoView: UIView {
    override class var layerClass: AnyClass { return AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { return layer as! AVPlayerLayer }
    private var queuePlayer: AVQueuePlayer?
    private var looper: AVPlayerLooper?

    override init(frame: CGRect) {
        super.init(frame: frame)
        playerLayer.videoGravity = .resizeAspectFill
        clipsToBounds = true
        layer.cornerRadius = 8
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func play(url: URL) {
        stop()
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        player.isMuted = true
        let playerLooper = AVPlayerLooper(player: player, templateItem: item)
        self.queuePlayer = player
        self.looper = playerLooper
        playerLayer.player = player
        player.play()
    }

    func stop() {
        queuePlayer?.pause()
        looper?.disableLooping()
        looper = nil
        queuePlayer = nil
        playerLayer.player = nil
    }
}

private struct MessageBubbleCallbacks {
    let onImageTap: (UIImage) -> Void
    let onViewOnceImageTap: () -> Void
    let onAudioTap: () -> Void
    let onVideoTap: () -> Void
    let onLinkTap: (URL) -> Void
    let onReplyTap: (String) -> Void
    let onReactionTap: (String) -> Void
    let onSwipeRightReply: () -> Void
    let onLongPressSelect: () -> Void
    let onLayoutNeedsUpdate: () -> Void
}

private final class DayPillLabel: UILabel {
    override var intrinsicContentSize: CGSize {
        let base = super.intrinsicContentSize
        return CGSize(width: base.width + 24, height: max(base.height, 24))
    }
}

private final class MessageBubbleCell: UITableViewCell {
    static let reuseId = "MessageBubbleCell"

    private let dayPillLabel = DayPillLabel()
    private var dayPillTopConstraint: NSLayoutConstraint?
    private var dayPillHeightConstraint: NSLayoutConstraint?

    private let senderAvatarView = UIView()
    private let senderAvatarLabel = UILabel()
    private let senderAvatarImageView = UIImageView()

    private let swipeReplyIndicator = UIImageView()
    private let bubbleView = UIView()
    private let bubbleStack = UIStackView()

    private let senderLabel = UILabel()

    private let replyCardView = UIView()
    private let replyAccentBar = UIView()
    private let replySenderLabel = UILabel()
    private let replyBodyLabel = UILabel()
    private var replyTargetId: String?

    private let messageImageView = SDAnimatedImageView()
    private let gifBadgeLabel = UILabel()
    private var imageHeightConstraint: NSLayoutConstraint?
    private var imageWidthConstraint: NSLayoutConstraint?

    private let loopingGifView = LoopingVideoView()
    private var loopingGifHeightConstraint: NSLayoutConstraint?
    private var loopingGifWidthConstraint: NSLayoutConstraint?

    private let mediaActionButton = UIButton(type: .system)
    private var mediaButtonHeightConstraint: NSLayoutConstraint?

    private let textRowStack = UIStackView()
    private let noticeIconView = UIImageView()
    private let messageLabel = UILabel()

    private let linkPreviewCard = UIView()
    private let linkTitleLabel = UILabel()
    private let linkHostLabel = UILabel()

    private let metaStack = UIStackView()
    private let metaLabel = UILabel()
    private let statusIconView = UIImageView()
    private let reactionsStack = UIStackView()

    private var leadingDirectConstraint: NSLayoutConstraint?
    private var leadingGroupAvatarConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    private var reactionsLeadingConstraint: NSLayoutConstraint?
    private var reactionsTrailingConstraint: NSLayoutConstraint?

    private var currentEventId: String?
    private var currentSenderId: String?
    private var loadedImage: UIImage?
    private var detectedURL: URL?
    private var callbacks: MessageBubbleCallbacks?
    private weak var parentViewController: UIViewController?
    private var mediaMode: MediaTapMode = .none
    private var swipeTriggered = false
    private var swipePanGesture: UIPanGestureRecognizer?
    private let swipeDelegate = SwipePanDelegate()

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

    override func prepareForReuse() {
        super.prepareForReuse()
        loopingGifView.stop()
        messageImageView.image = nil
        senderAvatarImageView.image = nil
        loadedImage = nil
        replyTargetId = nil
        mediaActionButton.isHidden = true
        mediaActionButton.setTitle(nil, for: .normal)
        mediaActionButton.setImage(nil, for: .normal)
        // Remove overlays
        messageImageView.subviews.forEach { if $0.tag == 9999 || $0.tag == 9998 { $0.removeFromSuperview() } }
    }

    private func setupGestures() {
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        bubbleView.addGestureRecognizer(longPress)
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
        dayPillLabel.layer.cornerRadius = 11
        dayPillLabel.clipsToBounds = true
        dayPillLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(dayPillLabel)

        swipeReplyIndicator.image = IconFactory.reply(size: 18, color: Theme.waTealGreen)
        swipeReplyIndicator.tintColor = Theme.waTealGreen
        swipeReplyIndicator.alpha = 0
        swipeReplyIndicator.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(swipeReplyIndicator)

        senderAvatarView.layer.cornerRadius = 14
        senderAvatarView.clipsToBounds = true
        senderAvatarView.translatesAutoresizingMaskIntoConstraints = false

        senderAvatarLabel.font = UIFont.boldSystemFont(ofSize: 11)
        senderAvatarLabel.textColor = .white
        senderAvatarLabel.textAlignment = .center
        senderAvatarLabel.translatesAutoresizingMaskIntoConstraints = false
        senderAvatarView.addSubview(senderAvatarLabel)

        senderAvatarImageView.contentMode = .scaleAspectFill
        senderAvatarImageView.clipsToBounds = true
        senderAvatarImageView.translatesAutoresizingMaskIntoConstraints = false
        senderAvatarView.addSubview(senderAvatarImageView)
        contentView.addSubview(senderAvatarView)

        bubbleView.layer.cornerRadius = 12
        bubbleView.layer.shadowColor = UIColor.black.cgColor
        bubbleView.layer.shadowOpacity = 0.06
        bubbleView.layer.shadowOffset = CGSize(width: 0, height: 1)
        bubbleView.layer.shadowRadius = 1.5
        bubbleView.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bubbleView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(bubbleView)

        senderLabel.font = UIFont.boldSystemFont(ofSize: 12.5)
        senderLabel.numberOfLines = 1
        senderLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        senderLabel.setContentCompressionResistancePriority(UILayoutPriority(751), for: .horizontal)

        replyCardView.layer.cornerRadius = 8
        replyCardView.clipsToBounds = true
        replyCardView.isUserInteractionEnabled = true
        replyCardView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleReplyCardTap)))

        replyAccentBar.translatesAutoresizingMaskIntoConstraints = false
        replySenderLabel.font = UIFont.boldSystemFont(ofSize: 12)
        replySenderLabel.lineBreakMode = .byTruncatingTail
        replySenderLabel.setContentCompressionResistancePriority(UILayoutPriority(760), for: .horizontal)
        replySenderLabel.numberOfLines = 1
        replyBodyLabel.font = UIFont.systemFont(ofSize: 12)
        replyBodyLabel.numberOfLines = 2
        replyBodyLabel.lineBreakMode = .byTruncatingTail
        replyBodyLabel.setContentCompressionResistancePriority(UILayoutPriority(760), for: .horizontal)

        let replyTextStack = UIStackView(arrangedSubviews: [replySenderLabel, replyBodyLabel])
        replyTextStack.axis = .vertical
        replyTextStack.spacing = 2
        replyTextStack.translatesAutoresizingMaskIntoConstraints = false

        replyCardView.addSubview(replyAccentBar)
        replyCardView.addSubview(replyTextStack)
        NSLayoutConstraint.activate([
            replyAccentBar.leadingAnchor.constraint(equalTo: replyCardView.leadingAnchor),
            replyAccentBar.topAnchor.constraint(equalTo: replyCardView.topAnchor),
            replyAccentBar.bottomAnchor.constraint(equalTo: replyCardView.bottomAnchor),
            replyAccentBar.widthAnchor.constraint(equalToConstant: 3.5),

            replyTextStack.leadingAnchor.constraint(equalTo: replyAccentBar.trailingAnchor, constant: 8),
            replyTextStack.trailingAnchor.constraint(equalTo: replyCardView.trailingAnchor, constant: -8),
            replyTextStack.topAnchor.constraint(equalTo: replyCardView.topAnchor, constant: 5),
            replyTextStack.bottomAnchor.constraint(equalTo: replyCardView.bottomAnchor, constant: -5)
        ])

        messageImageView.contentMode = .scaleAspectFill
        messageImageView.clipsToBounds = true
        messageImageView.layer.cornerRadius = 8
        messageImageView.isUserInteractionEnabled = true
        messageImageView.autoPlayAnimatedImage = true
        messageImageView.backgroundColor = UIColor(white: 0.92, alpha: 1)
        messageImageView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleImageTap)))

        gifBadgeLabel.text = "GIF"
        gifBadgeLabel.font = UIFont.boldSystemFont(ofSize: 10)
        gifBadgeLabel.textColor = .white
        gifBadgeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        gifBadgeLabel.textAlignment = .center
        gifBadgeLabel.layer.cornerRadius = 4
        gifBadgeLabel.clipsToBounds = true
        gifBadgeLabel.isHidden = true
        gifBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        messageImageView.addSubview(gifBadgeLabel)

        let imgHeight = messageImageView.heightAnchor.constraint(equalToConstant: 0)
        imgHeight.priority = UILayoutPriority(999)
        let imgWidth = messageImageView.widthAnchor.constraint(equalToConstant: 0)
        imgWidth.priority = UILayoutPriority(999)
        imageHeightConstraint = imgHeight
        imageWidthConstraint = imgWidth

        loopingGifView.translatesAutoresizingMaskIntoConstraints = false
        loopingGifView.isUserInteractionEnabled = true
        loopingGifView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleVideoGifTap)))
        let gifHeight = loopingGifView.heightAnchor.constraint(equalToConstant: 0)
        gifHeight.priority = UILayoutPriority(999)
        let gifWidth = loopingGifView.widthAnchor.constraint(equalToConstant: 0)
        gifWidth.priority = UILayoutPriority(999)
        loopingGifHeightConstraint = gifHeight
        loopingGifWidthConstraint = gifWidth

        let videoGifBadge = UILabel()
        videoGifBadge.text = "GIF"
        videoGifBadge.font = UIFont.boldSystemFont(ofSize: 10)
        videoGifBadge.textColor = .white
        videoGifBadge.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        videoGifBadge.textAlignment = .center
        videoGifBadge.layer.cornerRadius = 4
        videoGifBadge.clipsToBounds = true
        videoGifBadge.translatesAutoresizingMaskIntoConstraints = false
        loopingGifView.addSubview(videoGifBadge)
        NSLayoutConstraint.activate([
            gifBadgeLabel.leadingAnchor.constraint(equalTo: messageImageView.leadingAnchor, constant: 6),
            gifBadgeLabel.bottomAnchor.constraint(equalTo: messageImageView.bottomAnchor, constant: -6),
            gifBadgeLabel.widthAnchor.constraint(equalToConstant: 28),
            gifBadgeLabel.heightAnchor.constraint(equalToConstant: 16),

            videoGifBadge.leadingAnchor.constraint(equalTo: loopingGifView.leadingAnchor, constant: 6),
            videoGifBadge.bottomAnchor.constraint(equalTo: loopingGifView.bottomAnchor, constant: -6),
            videoGifBadge.widthAnchor.constraint(equalToConstant: 28),
            videoGifBadge.heightAnchor.constraint(equalToConstant: 16)
        ])

        mediaActionButton.backgroundColor = UIColor(red: 240/255, green: 244/255, blue: 242/255, alpha: 1)
        mediaActionButton.setTitleColor(Theme.waTealGreen, for: .normal)
        mediaActionButton.tintColor = Theme.waTealGreen
        mediaActionButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 13.5)
        mediaActionButton.layer.cornerRadius = 8
        mediaActionButton.contentHorizontalAlignment = .left
        mediaActionButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 12)
        mediaActionButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: -6)
        mediaActionButton.addTarget(self, action: #selector(handleMediaButtonTap), for: .touchUpInside)
        mediaActionButton.setContentCompressionResistancePriority(UILayoutPriority(900), for: .horizontal)
        let mediaBtnHeight = mediaActionButton.heightAnchor.constraint(equalToConstant: 36)
        mediaButtonHeightConstraint = mediaBtnHeight

        noticeIconView.contentMode = .scaleAspectFit
        noticeIconView.isHidden = true
        noticeIconView.setContentHuggingPriority(.required, for: .horizontal)
        noticeIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        noticeIconView.translatesAutoresizingMaskIntoConstraints = false
        noticeIconView.widthAnchor.constraint(equalToConstant: 15).isActive = true
        noticeIconView.heightAnchor.constraint(equalToConstant: 15).isActive = true

        messageLabel.textColor = Theme.primaryText
        messageLabel.numberOfLines = 0
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(handleMessageLabelTap)))
        messageLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        messageLabel.setContentCompressionResistancePriority(UILayoutPriority(1000), for: .horizontal)
        messageLabel.setContentHuggingPriority(.required, for: .vertical)
        messageLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        textRowStack.axis = .horizontal
        textRowStack.spacing = 6
        textRowStack.alignment = .top
        textRowStack.distribution = .fill
        textRowStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textRowStack.setContentCompressionResistancePriority(UILayoutPriority(1000), for: .horizontal)
        textRowStack.addArrangedSubview(noticeIconView)
        textRowStack.addArrangedSubview(messageLabel)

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
        metaLabel.setContentHuggingPriority(.required, for: .horizontal)
        metaLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        statusIconView.contentMode = .scaleAspectFit
        statusIconView.setContentHuggingPriority(.required, for: .horizontal)
        statusIconView.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusIconView.translatesAutoresizingMaskIntoConstraints = false
        statusIconView.widthAnchor.constraint(equalToConstant: 18).isActive = true
        statusIconView.heightAnchor.constraint(equalToConstant: 13).isActive = true

        let metaSpacer = UIView()
        metaSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        metaSpacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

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
        bubbleStack.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        bubbleStack.translatesAutoresizingMaskIntoConstraints = false
        bubbleStack.addArrangedSubview(senderLabel)
        bubbleStack.addArrangedSubview(replyCardView)
        bubbleStack.addArrangedSubview(messageImageView)
        bubbleStack.addArrangedSubview(loopingGifView)
        bubbleStack.addArrangedSubview(mediaActionButton)
        bubbleStack.addArrangedSubview(linkPreviewCard)
        bubbleStack.addArrangedSubview(textRowStack)
        bubbleStack.addArrangedSubview(metaStack)
        bubbleView.addSubview(bubbleStack)

        let dayTop = dayPillLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6)
        let dayHeight = dayPillLabel.heightAnchor.constraint(equalToConstant: 24)
        dayPillTopConstraint = dayTop
        dayPillHeightConstraint = dayHeight

        let leadDirect = bubbleView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12)
        let leadGroup = bubbleView.leadingAnchor.constraint(equalTo: senderAvatarView.trailingAnchor, constant: 6)
        let trail = bubbleView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12)
        leadingDirectConstraint = leadDirect
        leadingGroupAvatarConstraint = leadGroup
        trailingConstraint = trail

        let reactLead = reactionsStack.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 6)
        let reactTrail = reactionsStack.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -6)
        reactionsLeadingConstraint = reactLead
        reactionsTrailingConstraint = reactTrail

        NSLayoutConstraint.activate([
            dayTop,
            dayPillLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            dayHeight,

            senderAvatarView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 10),
            senderAvatarView.topAnchor.constraint(equalTo: bubbleView.topAnchor),
            senderAvatarView.widthAnchor.constraint(equalToConstant: 28),
            senderAvatarView.heightAnchor.constraint(equalToConstant: 28),

            senderAvatarLabel.centerXAnchor.constraint(equalTo: senderAvatarView.centerXAnchor),
            senderAvatarLabel.centerYAnchor.constraint(equalTo: senderAvatarView.centerYAnchor),

            senderAvatarImageView.topAnchor.constraint(equalTo: senderAvatarView.topAnchor),
            senderAvatarImageView.bottomAnchor.constraint(equalTo: senderAvatarView.bottomAnchor),
            senderAvatarImageView.leadingAnchor.constraint(equalTo: senderAvatarView.leadingAnchor),
            senderAvatarImageView.trailingAnchor.constraint(equalTo: senderAvatarView.trailingAnchor),

            swipeReplyIndicator.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            swipeReplyIndicator.centerYAnchor.constraint(equalTo: bubbleView.centerYAnchor),
            swipeReplyIndicator.widthAnchor.constraint(equalToConstant: 20),
            swipeReplyIndicator.heightAnchor.constraint(equalToConstant: 20),

            bubbleView.topAnchor.constraint(equalTo: dayPillLabel.bottomAnchor, constant: 4),
            bubbleView.widthAnchor.constraint(lessThanOrEqualTo: contentView.widthAnchor, multiplier: 0.80),
            bubbleView.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),

            reactionsStack.topAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: 2),
            reactionsStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),

            bubbleStack.topAnchor.constraint(equalTo: bubbleView.topAnchor, constant: 7),
            bubbleStack.bottomAnchor.constraint(equalTo: bubbleView.bottomAnchor, constant: -6),
            bubbleStack.leadingAnchor.constraint(equalTo: bubbleView.leadingAnchor, constant: 10),
            bubbleStack.trailingAnchor.constraint(equalTo: bubbleView.trailingAnchor, constant: -10)
        ])
    }

    func configure(
        with event: MXEvent,
        isOutgoing: Bool,
        senderName: String?,
        showGroupSenderAvatar: Bool,
        roomState: MXRoomState?,
        replyInfo: ReplyPreviewInfo?,
        showDayHeader: Bool,
        reactions: [MXReactionCount],
        isPlayingAudio: Bool,
        isSelected: Bool,
        isReadByOther: Bool,
        callbacks: MessageBubbleCallbacks,
        viewController: UIViewController
    ) {
        self.callbacks = callbacks
        self.parentViewController = viewController
        self.currentEventId = event.eventId
        self.currentSenderId = event.sender
        self.loadedImage = nil
        self.detectedURL = nil
        self.mediaMode = .none
        self.replyTargetId = replyInfo?.eventId
        loopingGifView.stop()

        backgroundColor = isSelected ? Theme.waTealGreen.withAlphaComponent(0.14) : .clear

        if showDayHeader {
            dayPillLabel.isHidden = false
            dayPillLabel.text = Theme.formatDayHeader(event.originServerTs)
            dayPillLabel.textAlignment = .center
            dayPillTopConstraint?.constant = 8
            dayPillHeightConstraint?.constant = 24
        } else {
            dayPillLabel.isHidden = true
            dayPillTopConstraint?.constant = 0
            dayPillHeightConstraint?.constant = 0
        }

        dayPillLabel.textColor = Theme.secondaryText
        dayPillLabel.backgroundColor = Theme.dayPillBackground
        bubbleView.backgroundColor = isOutgoing ? Theme.waOutgoingBubble : Theme.waIncomingBubble
        bubbleView.layer.shadowOpacity = 0.06
        mediaActionButton.backgroundColor = Theme.mediaButtonBackground
        linkPreviewCard.backgroundColor = Theme.linkCardBackground
        linkTitleLabel.textColor = Theme.primaryText
        metaLabel.textColor = Theme.secondaryText

        leadingDirectConstraint?.isActive = false
        leadingGroupAvatarConstraint?.isActive = false
        trailingConstraint?.isActive = false
        if isOutgoing {
            trailingConstraint?.isActive = true
        } else if showGroupSenderAvatar {
            leadingGroupAvatarConstraint?.isActive = true
        } else {
            leadingDirectConstraint?.isActive = true
        }
        reactionsLeadingConstraint?.isActive = !isOutgoing
        reactionsTrailingConstraint?.isActive = isOutgoing

        // Tampilkan avatar sender hanya untuk grup chat
        if showGroupSenderAvatar, let senderId = event.sender {
            senderAvatarView.isHidden = false
            let nameForInitials = senderName ?? senderId
            senderAvatarView.backgroundColor = Theme.avatarColor(for: senderId)
            senderAvatarLabel.text = Theme.initials(from: nameForInitials)
            if let cached = MatrixService.shared.cachedUserAvatar(for: senderId) {
                senderAvatarImageView.image = cached
            } else {
                senderAvatarImageView.image = nil
                MatrixService.shared.loadUserAvatar(for: senderId, in: roomState) { [weak self] img in
                    guard let self = self, self.currentSenderId == senderId else { return }
                    self.senderAvatarImageView.image = img
                }
            }
        } else {
            senderAvatarView.isHidden = true
        }

        if let senderName = senderName {
            senderLabel.isHidden = false
            senderLabel.text = senderName
            senderLabel.textColor = Theme.avatarColor(for: event.sender ?? senderName)
        } else {
            senderLabel.isHidden = true
            senderLabel.text = nil
        }

        if let reply = replyInfo {
            replyCardView.isHidden = false
            replyCardView.backgroundColor = Theme.linkCardBackground
            replyAccentBar.backgroundColor = reply.accentColor
            replySenderLabel.text = reply.senderName
            replySenderLabel.textColor = reply.accentColor
            replyBodyLabel.text = reply.body
            replyBodyLabel.textColor = Theme.secondaryText
        } else {
            replyCardView.isHidden = true
            replySenderLabel.text = nil
            replyBodyLabel.text = nil
        }

        messageLabel.font = UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize)
        messageLabel.attributedText = nil
        messageLabel.text = nil
        messageLabel.isUserInteractionEnabled = false
        noticeIconView.isHidden = true
        noticeIconView.image = nil
        textRowStack.isHidden = false
        linkPreviewCard.isHidden = true
        linkTitleLabel.text = nil
        linkHostLabel.text = nil
        messageImageView.isHidden = true
        messageImageView.contentMode = .scaleAspectFill
        messageImageView.backgroundColor = UIColor(white: 0.92, alpha: 1)
        gifBadgeLabel.isHidden = true
        imageHeightConstraint?.isActive = false
        imageWidthConstraint?.isActive = false
        loopingGifView.isHidden = true
        loopingGifHeightConstraint?.isActive = false
        loopingGifWidthConstraint?.isActive = false
        mediaActionButton.isHidden = true
        mediaActionButton.setTitle(nil, for: .normal)
        mediaActionButton.setImage(nil, for: .normal)
        mediaButtonHeightConstraint?.isActive = false

        if event.isRedactedEvent() {
            textRowStack.isHidden = false
            messageLabel.isHidden = false
            messageLabel.text = "Pesan ini telah dihapus"
            messageLabel.textColor = Theme.secondaryText
        } else if event.eventType == .roomEncrypted {
            textRowStack.isHidden = false
            messageLabel.isHidden = false
            messageLabel.textColor = Theme.secondaryText
            noticeIconView.isHidden = false
            if event.decryptionError != nil {
                noticeIconView.image = IconFactory.lock(size: 14, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                messageLabel.text = "Pesan terenkripsi"
            } else {
                noticeIconView.image = IconFactory.clock(size: 14, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                messageLabel.text = "Mendekripsi…"
            }
        } else {
            configureDecryptedContent(event, isPlayingAudio: isPlayingAudio, senderName: senderName)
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
                metaLabel.text = "\(editedTag)\(timeText)"
                statusIconView.isHidden = false
                let warnColor = UIColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
                statusIconView.image = IconFactory.warning(size: 13, color: warnColor)
                statusIconView.tintColor = warnColor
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

    private func configureDecryptedContent(_ event: MXEvent, isPlayingAudio: Bool, senderName: String?) {
        let isSticker = (event.type == kMXEventTypeStringSticker)
        let content = event.content ?? [:]
        let msgType = content["msgtype"] as? String
        let rawBody = (content["body"] as? String) ?? ""
        let body = replyTargetId != nil ? ChatRoomMessageHelper.stripReplyFallback(from: rawBody) : rawBody
        let info = content["info"] as? [String: Any]
        let mime = (info?["mimetype"] as? String)?.lowercased() ?? ""
        let isViewOnce = MatrixService.shared.isViewOnceEvent(event)
        let viewOnceOpened = MatrixService.shared.hasOpenedViewOnce(eventId: event.eventId)

        if isSticker {
            if MatrixService.shared.isMediaKnownFailed(for: event) {
                messageImageView.isHidden = true
                imageHeightConstraint?.isActive = false
                imageWidthConstraint?.isActive = false
                bubbleView.backgroundColor = Theme.waIncomingBubble
                noticeIconView.isHidden = false
                noticeIconView.image = IconFactory.stickerIcon(size: 15, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                messageLabel.textColor = Theme.secondaryText
                messageLabel.text = "Stiker"
                return
            }
            bubbleView.backgroundColor = .clear
            bubbleView.layer.shadowOpacity = 0
            messageImageView.isHidden = false
            messageImageView.image = nil
            messageImageView.contentMode = .scaleAspectFit
            messageImageView.backgroundColor = .clear
            imageHeightConstraint?.constant = 148
            imageWidthConstraint?.constant = 148
            imageHeightConstraint?.isActive = true
            imageWidthConstraint?.isActive = true
            textRowStack.isHidden = true
            messageLabel.isHidden = true

            let expectedId = event.eventId
            MatrixService.shared.loadImage(for: event) { [weak self] img in
                guard let self = self, self.currentEventId == expectedId else { return }
                if let img = img {
                    self.loadedImage = img
                    self.messageImageView.image = img
                } else {
                    self.messageImageView.isHidden = true
                    self.imageHeightConstraint?.isActive = false
                    self.imageWidthConstraint?.isActive = false
                    self.bubbleView.backgroundColor = Theme.waIncomingBubble
                    self.noticeIconView.isHidden = false
                    self.noticeIconView.image = IconFactory.stickerIcon(size: 15, color: Theme.secondaryText)
                    self.noticeIconView.tintColor = Theme.secondaryText
                    self.textRowStack.isHidden = false
                    self.messageLabel.isHidden = false
                    self.messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                    self.messageLabel.textColor = Theme.secondaryText
                    self.messageLabel.text = "Stiker"
                }
            }
            return
        }

        if msgType == "m.image" {
            if isViewOnce {
                if MatrixService.shared.isMediaKnownFailed(for: event) {
                    mediaMode = .none
                    mediaActionButton.isHidden = true
                    mediaButtonHeightConstraint?.isActive = false
                    noticeIconView.isHidden = false
                    noticeIconView.image = IconFactory.eye(visible: true, size: 15, color: Theme.secondaryText)
                    noticeIconView.tintColor = Theme.secondaryText
                    textRowStack.isHidden = false
                    messageLabel.isHidden = false
                    messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                    messageLabel.textColor = Theme.secondaryText
                    messageLabel.text = "Foto sekali lihat"
                    return
                }
                mediaActionButton.isHidden = false
                mediaButtonHeightConstraint?.constant = 38
                mediaButtonHeightConstraint?.isActive = true
                mediaActionButton.setImage(IconFactory.eye(visible: !viewOnceOpened, size: 17, color: Theme.waTealGreen), for: .normal)
                mediaActionButton.tintColor = Theme.waTealGreen
                if viewOnceOpened {
                    mediaMode = .none
                    mediaActionButton.setTitle("Foto sekali lihat (sudah dibuka)", for: .normal)
                } else {
                    mediaMode = .viewOnceImage
                    mediaActionButton.setTitle("Foto sekali lihat - ketuk untuk buka", for: .normal)
                }
                textRowStack.isHidden = true
                messageLabel.isHidden = true
                return
            }

            if MatrixService.shared.isMediaKnownFailed(for: event) {
                messageImageView.isHidden = true
                imageHeightConstraint?.isActive = false
                imageWidthConstraint?.isActive = false
                noticeIconView.isHidden = false
                noticeIconView.image = IconFactory.camera(size: 15, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                messageLabel.textColor = Theme.secondaryText
                messageLabel.text = "Foto"
                return
            }

            let isGif = (mime == "image/gif") || body.lowercased().hasSuffix(".gif")
            gifBadgeLabel.isHidden = !isGif
            messageImageView.isHidden = false
            messageImageView.image = nil
            imageHeightConstraint?.constant = 175
            imageWidthConstraint?.constant = 215
            imageHeightConstraint?.isActive = true
            imageWidthConstraint?.isActive = true

            let expectedId = event.eventId
            messageImageView.isHidden = false
            messageImageView.image = nil
            messageImageView.contentMode = .scaleAspectFill
            messageImageView.backgroundColor = Theme.cardBackground
            imageHeightConstraint?.constant = 220
            imageWidthConstraint?.constant = 220
            imageHeightConstraint?.isActive = true
            imageWidthConstraint?.isActive = true

            MatrixService.shared.loadImage(for: event) { [weak self] img in
                guard let self = self, self.currentEventId == expectedId else { return }
                if let img = img {
                    self.loadedImage = img
                    self.messageImageView.image = img
                } else {
                    self.messageImageView.isHidden = true
                    self.imageHeightConstraint?.isActive = false
                    self.imageWidthConstraint?.isActive = false
                    self.noticeIconView.isHidden = false
                    self.noticeIconView.image = IconFactory.camera(size: 15, color: Theme.secondaryText)
                    self.noticeIconView.tintColor = Theme.secondaryText
                    self.textRowStack.isHidden = false
                    self.messageLabel.isHidden = false
                    self.messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                    self.messageLabel.textColor = Theme.secondaryText
                    self.messageLabel.text = "Foto"
                }
            }

            if !ChatRoomMessageHelper.isImageFilename(body) {
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                applyFormattedText(body)
            } else {
                textRowStack.isHidden = true
                messageLabel.isHidden = true
            }
            return
        }

        if msgType == "m.audio" {
            let durMs = (info?["duration"] as? Int) ?? 0
            let secs = max(1, durMs / 1000)
            let durStr = durMs > 0 ? String(format: " · %d:%02d", secs / 60, secs % 60) : ""
            if MatrixService.shared.isMediaKnownFailed(for: event) {
                mediaMode = .none
                mediaActionButton.isHidden = true
                mediaButtonHeightConstraint?.isActive = false
                noticeIconView.isHidden = false
                noticeIconView.image = IconFactory.mic(size: 15, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                messageLabel.textColor = Theme.secondaryText
                messageLabel.text = "Pesan suara\(durStr)"
                return
            }
            mediaMode = .audio
            mediaActionButton.isHidden = false
            mediaButtonHeightConstraint?.constant = 32
            mediaButtonHeightConstraint?.isActive = true
            mediaActionButton.backgroundColor = .clear
            mediaActionButton.layer.cornerRadius = 0
            mediaActionButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 6)
            mediaActionButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: -6)
            let iconImg = isPlayingAudio ? IconFactory.pause(size: 16, color: Theme.waTealGreen) : IconFactory.play(size: 16, color: Theme.waTealGreen)
            mediaActionButton.setImage(iconImg, for: .normal)
            mediaActionButton.tintColor = Theme.waTealGreen
            mediaActionButton.setTitleColor(Theme.primaryText, for: .normal)
            mediaActionButton.titleLabel?.font = UIFont.systemFont(ofSize: max(13, Theme.currentFontScale.messageFontSize - 1), weight: .medium)
            mediaActionButton.setTitle((isPlayingAudio ? "Memutar" : "Pesan suara") + durStr, for: .normal)
            textRowStack.isHidden = true
            messageLabel.isHidden = true
            return
        }

        if msgType == "m.video" {
            let isGifVideo = ((content["fi.mau.whatsapp.gif"] as? Bool) == true)
                || ((info?["fi.mau.whatsapp.gif"] as? Bool) == true)
                || ((info?["com.beeper.gif"] as? Bool) == true)
                || ((info?["gif"] as? Bool) == true)
                || body.lowercased().hasSuffix(".gif")

            if isGifVideo && !isViewOnce {
                if MatrixService.shared.isMediaKnownFailed(for: event) {
                    loopingGifView.isHidden = true
                    loopingGifHeightConstraint?.isActive = false
                    loopingGifWidthConstraint?.isActive = false
                    noticeIconView.isHidden = false
                    noticeIconView.image = IconFactory.video(size: 15, color: Theme.secondaryText)
                    noticeIconView.tintColor = Theme.secondaryText
                    textRowStack.isHidden = false
                    messageLabel.isHidden = false
                    messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                    messageLabel.textColor = Theme.secondaryText
                    messageLabel.text = "GIF"
                    return
                }
                loopingGifView.isHidden = false
                loopingGifHeightConstraint?.constant = 170
                loopingGifWidthConstraint?.constant = 215
                loopingGifHeightConstraint?.isActive = true
                loopingGifWidthConstraint?.isActive = true
                textRowStack.isHidden = true
                messageLabel.isHidden = true
                let expectedId = event.eventId
                MatrixService.shared.loadMediaFile(for: event, preferredExtension: "mp4") { [weak self] url in
                    guard let self = self, self.currentEventId == expectedId, let url = url else { return }
                    self.loopingGifView.play(url: url)
                }
                return
            }

            if MatrixService.shared.isMediaKnownFailed(for: event) {
                messageImageView.isHidden = true
                imageHeightConstraint?.constant = 0
                imageWidthConstraint?.constant = 0
                imageHeightConstraint?.isActive = false
                imageWidthConstraint?.isActive = false
                mediaActionButton.isHidden = true
                mediaButtonHeightConstraint?.isActive = false
                noticeIconView.isHidden = false
                noticeIconView.image = IconFactory.video(size: 15, color: Theme.secondaryText)
                noticeIconView.tintColor = Theme.secondaryText
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                messageLabel.textColor = Theme.secondaryText
                let durMs = (info?["duration"] as? Int) ?? 0
                let secs = max(1, durMs / 1000)
                let durStr = durMs > 0 ? String(format: " · %d:%02d", secs / 60, secs % 60) : ""
                messageLabel.text = "Video\(durStr)"
                return
            }

            mediaMode = .video
            mediaActionButton.isHidden = false
            mediaButtonHeightConstraint?.constant = 38
            mediaButtonHeightConstraint?.isActive = true

            messageImageView.isHidden = false
            messageImageView.image = nil
            messageImageView.contentMode = .scaleAspectFill
            messageImageView.backgroundColor = UIColor(white: 0.90, alpha: 1)
            imageHeightConstraint?.constant = 170
            imageWidthConstraint?.constant = 215
            imageHeightConstraint?.isActive = true
            imageWidthConstraint?.isActive = true

            let expectedId = event.eventId
            MatrixService.shared.loadImage(for: event) { [weak self] img in
                guard let self = self, self.currentEventId == expectedId else { return }
                if let img = img {
                    self.loadedImage = img
                    self.messageImageView.image = img
                } else {
                    self.messageImageView.isHidden = true
                    self.imageHeightConstraint?.constant = 0
                    self.imageWidthConstraint?.constant = 0
                    self.imageHeightConstraint?.isActive = false
                    self.imageWidthConstraint?.isActive = false
                    self.noticeIconView.isHidden = false
                    self.noticeIconView.image = IconFactory.video(size: 15, color: Theme.secondaryText)
                    self.noticeIconView.tintColor = Theme.secondaryText
                    self.textRowStack.isHidden = false
                    self.messageLabel.isHidden = false
                    self.messageLabel.font = UIFont.systemFont(ofSize: max(12, Theme.currentFontScale.messageFontSize - 1))
                    self.messageLabel.textColor = Theme.secondaryText
                    let durMs = (info?["duration"] as? Int) ?? 0
                    let secs = max(1, durMs / 1000)
                    let durStr = durMs > 0 ? String(format: " · %d:%02d", secs / 60, secs % 60) : ""
                    self.messageLabel.text = "Video\(durStr)"
                }
            }

            if isViewOnce && viewOnceOpened {
                mediaMode = .none
                mediaActionButton.setImage(IconFactory.eye(visible: false, size: 17, color: Theme.waTealGreen), for: .normal)
                mediaActionButton.tintColor = Theme.waTealGreen
                mediaActionButton.setTitle("Video sekali lihat (Sudah dibuka)", for: .normal)
            } else {
                let durMs = (info?["duration"] as? Int) ?? 0
                let secs = max(1, durMs / 1000)
                let durStr = durMs > 0 ? String(format: "%d:%02d", secs / 60, secs % 60) : ""
                let iconImg = isViewOnce ? IconFactory.eye(visible: true, size: 17, color: Theme.waTealGreen) : IconFactory.play(size: 16, color: Theme.waTealGreen)
                mediaActionButton.setImage(iconImg, for: .normal)
                mediaActionButton.tintColor = Theme.waTealGreen
                mediaActionButton.setTitle("", for: .normal)
                mediaActionButton.isHidden = true
                
                // Add duration overlay ke image
                if !durStr.isEmpty {
                    self.addDurationOverlay(to: messageImageView, duration: durStr)
                }
            }

            let caption = ChatRoomMessageHelper.stripReplyFallback(from: rawBody)
            if !caption.isEmpty && !ChatRoomMessageHelper.isImageFilename(caption) && caption.lowercased() != "video" {
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                applyFormattedText(caption)
            } else {
                textRowStack.isHidden = true
                messageLabel.isHidden = true
            }
            return
        }

        if msgType == "m.file" {
            let contentFilename = (content["filename"] as? String) ?? ""
            let rawName = !contentFilename.isEmpty ? contentFilename : body
            let fileName = rawName.isEmpty ? "Berkas" : rawName
            let ext = URL(fileURLWithPath: fileName).pathExtension.uppercased()
            let isContact = ext == "VCF" || mime.contains("vcard")
            if isContact {
                let contactName = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
                noticeIconView.isHidden = false
                noticeIconView.image = IconFactory.phone(size: 16, color: Theme.waTealGreen)
                noticeIconView.tintColor = Theme.waTealGreen
                let combined = NSMutableAttributedString(
                    string: contactName.isEmpty ? "Kontak" : contactName,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize, weight: .medium),
                        .foregroundColor: Theme.primaryText
                    ]
                )
                combined.append(NSAttributedString(
                    string: "\nKontak WhatsApp",
                    attributes: [
                        .font: UIFont.systemFont(ofSize: max(11, Theme.currentFontScale.messageFontSize - 3), weight: .regular),
                        .foregroundColor: Theme.secondaryText
                    ]
                ))
                textRowStack.isHidden = false
                messageLabel.isHidden = false
                messageLabel.attributedText = combined
                return
            }
            let sizeBytes = (info?["size"] as? Int64) ?? Int64((info?["size"] as? Int) ?? 0)
            let sizeText: String
            if sizeBytes >= 1_048_576 {
                sizeText = String(format: "%.1f MB", Double(sizeBytes) / 1_048_576.0).replacingOccurrences(of: ".0 ", with: " ")
            } else if sizeBytes >= 1024 {
                sizeText = "\(max(1, sizeBytes / 1024)) KB"
            } else if sizeBytes > 0 {
                sizeText = "\(sizeBytes) B"
            } else {
                sizeText = ""
            }
            let metaParts = [ext.isEmpty ? "FILE" : ext, sizeText].filter { !$0.isEmpty }
            let metaLine = metaParts.joined(separator: " · ")

            noticeIconView.isHidden = false
            noticeIconView.image = IconFactory.document(size: 18, color: Theme.secondaryText)
            noticeIconView.tintColor = Theme.secondaryText

            let titleAttr = NSAttributedString(
                string: fileName,
                attributes: [
                    .font: UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize, weight: .medium),
                    .foregroundColor: Theme.primaryText
                ]
            )
            let subAttr = NSAttributedString(
                string: "\n\(metaLine)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(11, Theme.currentFontScale.messageFontSize - 3), weight: .regular),
                    .foregroundColor: Theme.secondaryText
                ]
            )
            let combined = NSMutableAttributedString(attributedString: titleAttr)
            if !metaLine.isEmpty { combined.append(subAttr) }

            textRowStack.isHidden = false
            messageLabel.isHidden = false
            messageLabel.attributedText = combined
            return
        }

        if msgType == "m.location" {
            let title = "Lokasi"
            let subtitle = body.isEmpty ? "Lihat di WhatsApp/Beeper" : body
            noticeIconView.isHidden = false
            noticeIconView.image = IconFactory.pin(size: 16, color: Theme.waTealGreen)
            noticeIconView.tintColor = Theme.waTealGreen
            let combined = NSMutableAttributedString(
                string: title,
                attributes: [
                    .font: UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize, weight: .medium),
                    .foregroundColor: Theme.primaryText
                ]
            )
            combined.append(NSAttributedString(
                string: "\n\(subtitle)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(11, Theme.currentFontScale.messageFontSize - 3), weight: .regular),
                    .foregroundColor: Theme.secondaryText
                ]
            ))
            textRowStack.isHidden = false
            messageLabel.isHidden = false
            messageLabel.attributedText = combined
            return
        }

        textRowStack.isHidden = false
        messageLabel.isHidden = false
        messageLabel.textColor = Theme.primaryText
        if msgType == "m.emote" {
            let actor = senderName ?? MatrixService.shared.cleanDisplayName(for: event.sender, roomState: nil)
            messageLabel.font = UIFont.italicSystemFont(ofSize: Theme.currentFontScale.messageFontSize)
            messageLabel.text = "* \(actor) \(body)"
            return
        }

        if ChatRoomMessageHelper.isPureShortEmoji(body) {
            messageLabel.font = UIFont.systemFont(ofSize: 34)
            messageLabel.text = body
            return
        }

        let lowerBody = body.lowercased()
        let isCallText = lowerBody.contains("incoming call") || lowerBody.contains("missed call") || lowerBody.contains("voice call") || lowerBody.contains("video call")
        if isCallText {
            let isVideo = lowerBody.contains("video call")
            let title = isVideo ? "Video call" : "Voice call"
            let subtitle: String
            if lowerBody.contains("missed") {
                subtitle = "Missed call"
            } else if lowerBody.contains("another device") {
                subtitle = "Answered on another device"
            } else if lowerBody.contains("whatsapp app") || lowerBody.contains("incoming") {
                subtitle = "Incoming call"
            } else {
                subtitle = body
            }
            noticeIconView.isHidden = false
            noticeIconView.image = isVideo ? IconFactory.video(size: 16, color: Theme.secondaryText) : IconFactory.phone(size: 16, color: Theme.secondaryText)
            noticeIconView.tintColor = Theme.secondaryText

            let combined = NSMutableAttributedString(
                string: title,
                attributes: [
                    .font: UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize, weight: .medium),
                    .foregroundColor: Theme.primaryText
                ]
            )
            combined.append(NSAttributedString(
                string: "\n\(subtitle)",
                attributes: [
                    .font: UIFont.systemFont(ofSize: max(11, Theme.currentFontScale.messageFontSize - 3), weight: .regular),
                    .foregroundColor: Theme.secondaryText
                ]
            ))
            messageLabel.attributedText = combined
            return
        }

        let isForwarded = ((content["fi.mau.whatsapp.forwarded"] as? Bool) == true)
            || lowerBody.contains("forwarded message")
        if isForwarded {
            var stripped = body
                .replacingOccurrences(of: "> Forwarded message\n", with: "", options: [.caseInsensitive])
                .replacingOccurrences(of: "Forwarded message:\n", with: "", options: [.caseInsensitive])
                .replacingOccurrences(of: "Forwarded message\n", with: "", options: [.caseInsensitive])
                .replacingOccurrences(of: "Forwarded message:", with: "", options: [.caseInsensitive])
                .replacingOccurrences(of: "Forwarded message", with: "", options: [.caseInsensitive])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            while let first = stripped.unicodeScalars.first {
                let v = first.value
                let isArrowOrSymbol = (v >= 0x2190 && v <= 0x21FF)
                    || (v >= 0x27F0 && v <= 0x27FF)
                    || (v >= 0x2900 && v <= 0x297F)
                    || (v >= 0x2B00 && v <= 0x2BFF)
                    || first == ">" || first == "»" || first == "›" || first == "•" || first == " " || first == "\n" || first == "\t"
                if isArrowOrSymbol {
                    stripped.unicodeScalars.removeFirst()
                } else {
                    break
                }
            }

            let header = NSMutableAttributedString()
            let att = NSTextAttachment()
            att.image = IconFactory.forward(size: 13, color: Theme.secondaryText)
            att.bounds = CGRect(x: 0, y: -2, width: 13, height: 13)
            header.append(NSAttributedString(attachment: att))
            header.append(NSAttributedString(
                string: " Forwarded\n",
                attributes: [
                    .font: UIFont.italicSystemFont(ofSize: max(11, Theme.currentFontScale.messageFontSize - 2)),
                    .foregroundColor: Theme.secondaryText
                ]
            ))
            applyFormattedText(stripped.isEmpty ? " " : stripped)
            let bodyAttr = messageLabel.attributedText ?? NSAttributedString(string: stripped)
            header.append(bodyAttr)
            messageLabel.attributedText = header
            return
        }

        let looksLikeWhatsappMediaError = (lowerBody.contains("whatsapp.com") && (lowerBody.contains("media") || lowerBody.contains("unduh") || lowerBody.contains("download")))
            || lowerBody.contains("faq.whatsapp.com")
        if looksLikeWhatsappMediaError {
            noticeIconView.isHidden = false
            noticeIconView.image = IconFactory.warning(size: 15, color: Theme.warningText)
            noticeIconView.tintColor = Theme.warningText
            messageLabel.textColor = Theme.secondaryText
            messageLabel.text = "Media dari WhatsApp tidak tersedia di bridge. Buka chat di Beeper/WhatsApp sumber, lalu sinkronkan lagi."
            detectedURL = LinkPreviewService.shared.firstURL(in: body)
            if detectedURL != nil {
                messageLabel.isUserInteractionEnabled = true
            }
            return
        }

        applyFormattedText(body.isEmpty ? "(Pesan kosong)" : body)

        if let url = LinkPreviewService.shared.firstURL(in: body) {
            detectedURL = url
            if let cachedMeta = LinkPreviewService.shared.cachedMetadata(for: url) {
                linkPreviewCard.isHidden = false
                linkTitleLabel.text = cachedMeta.title
                linkHostLabel.text = cachedMeta.host
            } else {
                // Tampilkan host card ringan langsung sambil mengambil judul halaman tanpa perlu diklik
                linkPreviewCard.isHidden = false
                linkTitleLabel.text = url.host ?? url.absoluteString
                linkHostLabel.text = url.absoluteString
                let expectedId = event.eventId
                LinkPreviewService.shared.fetchMetadata(for: url) { [weak self] meta in
                    guard let self = self, self.currentEventId == expectedId, let meta = meta else { return }
                    self.linkTitleLabel.text = meta.title
                    self.linkHostLabel.text = meta.host
                    self.callbacks?.onLayoutNeedsUpdate()
                }
            }
        }
    }

    private func applyFormattedText(_ text: String) {
        let matches = LinkPreviewService.shared.urlMatches(in: text)
        if matches.isEmpty {
            messageLabel.textColor = Theme.primaryText
            messageLabel.text = text
            messageLabel.isUserInteractionEnabled = false
            return
        }

        if detectedURL == nil {
            detectedURL = matches.first?.0
        }
        messageLabel.isUserInteractionEnabled = true
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [
                .font: messageLabel.font ?? UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize),
                .foregroundColor: Theme.primaryText
            ]
        )
        for (_, range) in matches {
            attr.addAttributes([
                .foregroundColor: Theme.waLinkBlue,
                .underlineStyle: NSUnderlineStyle.single.rawValue
            ], range: range)
        }
        messageLabel.attributedText = attr
    }

    @objc private func handleMessageLabelTap() {
        if let url = detectedURL {
            callbacks?.onLinkTap(url)
        }
    }
    
    private func addDurationOverlay(to imageView: UIImageView, duration: String) {
        // Remove existing overlay
        imageView.subviews.forEach { view in
            if view.tag == 9999 { view.removeFromSuperview() }
        }
        
        // Play button di tengah
        let playBtn = UIButton(type: .system)
        playBtn.tag = 9999
        playBtn.setImage(IconFactory.play(size: 28, color: .white), for: .normal)
        playBtn.tintColor = .white
        playBtn.backgroundColor = UIColor(white: 0, alpha: 0.5)
        playBtn.layer.cornerRadius = 20
        playBtn.isUserInteractionEnabled = false
        imageView.addSubview(playBtn)
        playBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            playBtn.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            playBtn.centerYAnchor.constraint(equalTo: imageView.centerYAnchor),
            playBtn.widthAnchor.constraint(equalToConstant: 40),
            playBtn.heightAnchor.constraint(equalToConstant: 40)
        ])
        
        // Duration di kanan bawah
        let durationContainer = UIView()
        durationContainer.tag = 9998
        durationContainer.backgroundColor = UIColor(white: 0, alpha: 0.6)
        durationContainer.layer.cornerRadius = 4
        durationContainer.clipsToBounds = true
        
        let label = UILabel()
        label.text = duration
        label.font = UIFont.boldSystemFont(ofSize: 11)
        label.textColor = .white
        label.textAlignment = .center
        
        durationContainer.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: durationContainer.topAnchor, constant: 2),
            label.bottomAnchor.constraint(equalTo: durationContainer.bottomAnchor, constant: -2),
            label.leadingAnchor.constraint(equalTo: durationContainer.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: durationContainer.trailingAnchor, constant: -4)
        ])
        
        imageView.addSubview(durationContainer)
        durationContainer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            durationContainer.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: -6),
            durationContainer.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: -6)
        ])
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
            let showCount = item.count > 1
            let titleText = showCount ? "\(item.reaction) \(item.count)" : item.reaction
            btn.setTitle(titleText, for: .normal)
            if #available(iOS 13.0, *) {
                let attrString = NSMutableAttributedString(string: titleText)
                attrString.setAttributes(
                    [NSAttributedString.Key.font: EmojiFixHelper.emojiFont(size: showCount ? 12 : 14)],
                    range: NSRange(location: 0, length: (item.reaction as NSString).length)
                )
                btn.setAttributedTitle(attrString, for: .normal)
            } else {
                btn.titleLabel?.font = UIFont.systemFont(ofSize: showCount ? 12 : 14)
            }
            let activeTextColor = Theme.isDark ? UIColor.white : Theme.waHeaderGreen
            btn.setTitleColor(item.myUserHasReacted ? activeTextColor : Theme.primaryText, for: .normal)
            btn.backgroundColor = item.myUserHasReacted ? Theme.waOutgoingBubble : Theme.cardBackground
            btn.layer.cornerRadius = showCount ? 11 : 13
            btn.layer.borderWidth = 0.5
            btn.layer.borderColor = Theme.separatorColor.cgColor
            btn.contentEdgeInsets = showCount
                ? UIEdgeInsets(top: 2, left: 7, bottom: 2, right: 7)
                : .zero
            if !showCount {
                btn.titleLabel?.textAlignment = .center
                btn.widthAnchor.constraint(equalToConstant: 26).isActive = true
                btn.heightAnchor.constraint(equalToConstant: 26).isActive = true
            }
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

    @objc private func handleReplyCardTap() {
        if let id = replyTargetId {
            callbacks?.onReplyTap(id)
        }
    }

    @objc private func handleVideoGifTap() {
        callbacks?.onVideoTap()
    }

    @objc private func handleReactionPillTap(_ sender: UIButton) {
        if let emoji = sender.accessibilityLabel {
            callbacks?.onReactionTap(emoji)
        }
    }
}

// MARK: - Helper Localizer Reply & Preview Gambar

private final class SwipePanDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var panGesture: UIPanGestureRecognizer?
    weak var targetView: UIView?

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === panGesture,
              let pan = gestureRecognizer as? UIPanGestureRecognizer,
              let target = targetView else {
            return true
        }
        let v = pan.velocity(in: target)
        return v.x > 80 && abs(v.x) > abs(v.y) * 3.0 && abs(v.y) < 35
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }
}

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
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let iv = SDAnimatedImageView()
        iv.image = image
        iv.contentMode = .scaleAspectFit
        iv.autoPlayAnimatedImage = true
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
