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
    private var isPaginating = false

    // Audio playback & recording
    private var audioPlayer: AVAudioPlayer?
    private var playingEventId: String?
    private var audioRecorder: AVAudioRecorder?
    private var recordingFileURL: URL?
    private var recordingStartDate: Date?
    private var recordingTimer: Timer?

    private let tableView = UITableView(frame: .zero, style: .plain)
    private let loadOlderButton = UIButton(type: .system)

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
            liveTimeline?.removeListener(listener)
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
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.waChatBackground
        setupNavTitle()
        setupTableView()
        setupComposer()
        setupKeyboardObservers()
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

    private func setupNavTitle() {
        let name = MatrixService.shared.displayName(for: room)
        let titleView = UIView()

        let nameLbl = UILabel()
        nameLbl.text = name
        nameLbl.font = UIFont.boldSystemFont(ofSize: 16)
        nameLbl.textColor = .white
        nameLbl.lineBreakMode = .byTruncatingTail

        let subLbl = UILabel()
        let isEncrypted = room.summary?.isEncrypted ?? false
        subLbl.text = isEncrypted ? "Beeper Cloud · Terenkripsi" : "Beeper Cloud"
        subLbl.font = UIFont.systemFont(ofSize: 11)
        subLbl.textColor = UIColor.white.withAlphaComponent(0.85)

        let stack = UIStackView(arrangedSubviews: [nameLbl, subLbl])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        titleView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: titleView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: titleView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: titleView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: titleView.trailingAnchor)
        ])
        navigationItem.titleView = titleView
    }

    private func setupTableView() {
        loadOlderButton.setTitle("Muat pesan sebelumnya", for: .normal)
        loadOlderButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 13)
        loadOlderButton.setTitleColor(Theme.waTealGreen, for: .normal)
        loadOlderButton.frame = CGRect(x: 0, y: 0, width: 320, height: 38)
        loadOlderButton.addTarget(self, action: #selector(handleLoadOlder), for: .touchUpInside)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = Theme.waChatBackground
        tableView.separatorStyle = .none
        tableView.keyboardDismissMode = .interactive
        tableView.dataSource = self
        tableView.delegate = self
        tableView.estimatedRowHeight = 80
        tableView.rowHeight = UITableView.automaticDimension
        tableView.tableHeaderView = loadOlderButton
        tableView.register(MessageBubbleCell.self, forCellReuseIdentifier: MessageBubbleCell.reuseId)
        view.addSubview(tableView)
    }

    private func setupComposer() {
        // Context Bar (Balas atau Edit pesan)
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

        // Voice Recording Bar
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

        // Bottom Composer
        composerContainer.backgroundColor = Theme.waChatBackground
        composerContainer.translatesAutoresizingMaskIntoConstraints = false

        attachButton.setTitle("+", for: .normal)
        attachButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 24)
        attachButton.setTitleColor(Theme.waTealGreen, for: .normal)
        attachButton.backgroundColor = .white
        attachButton.layer.cornerRadius = 19
        attachButton.addTarget(self, action: #selector(handleAttach), for: .touchUpInside)
        attachButton.translatesAutoresizingMaskIntoConstraints = false

        textView.font = UIFont.systemFont(ofSize: Theme.currentFontScale.messageFontSize)
        textView.textColor = Theme.primaryText
        textView.backgroundColor = .white
        textView.layer.cornerRadius = 18
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        textView.isScrollEnabled = false
        textView.delegate = self
        textView.translatesAutoresizingMaskIntoConstraints = false

        actionButton.titleLabel?.font = UIFont.boldSystemFont(ofSize: 18)
        actionButton.setTitleColor(.white, for: .normal)
        actionButton.backgroundColor = Theme.waAccentGreen
        actionButton.layer.cornerRadius = 19
        actionButton.addTarget(self, action: #selector(handleActionButtonTap), for: .touchUpInside)
        actionButton.translatesAutoresizingMaskIntoConstraints = false

        composerContainer.addSubview(attachButton)
        composerContainer.addSubview(textView)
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

        let tvHeight = textView.heightAnchor.constraint(equalToConstant: 38)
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

            attachButton.leadingAnchor.constraint(equalTo: composerContainer.leadingAnchor, constant: 8),
            attachButton.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -8),
            attachButton.widthAnchor.constraint(equalToConstant: 38),
            attachButton.heightAnchor.constraint(equalToConstant: 38),

            textView.topAnchor.constraint(equalTo: composerContainer.topAnchor, constant: 6),
            textView.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -8),
            textView.leadingAnchor.constraint(equalTo: attachButton.trailingAnchor, constant: 6),
            textView.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -6),
            tvHeight,

            actionButton.trailingAnchor.constraint(equalTo: composerContainer.trailingAnchor, constant: -8),
            actionButton.bottomAnchor.constraint(equalTo: composerContainer.bottomAnchor, constant: -8),
            actionButton.widthAnchor.constraint(equalToConstant: 38),
            actionButton.heightAnchor.constraint(equalToConstant: 38)
        ])
    }

    private func updateActionButtonAppearance() {
        let hasText = !(textView.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        actionButton.setTitle(hasText ? "➤" : "🎤", for: .normal)
    }

    private func setupKeyboardObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleSentStateChange), name: Notification.Name(kMXEventDidChangeSentStateNotification), object: nil)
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

    @objc private func handleSentStateChange() {
        DispatchQueue.main.async { [weak self] in
            self?.tableView.reloadData()
        }
    }

    // MARK: - Matrix Timeline & Aggregations (Reaksi & Edit)

    private func setupTimeline() {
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

            self.paginateBackwards(count: 30, scrollToBottomOnFinish: true)
        }
    }

    private func setupAggregationListeners() {
        guard let aggregations = MatrixService.shared.session?.aggregations else { return }

        reactionListener = aggregations.listenToReactionCountUpdate(inRoom: room.roomId) { [weak self] _ in
            DispatchQueue.main.async {
                self?.tableView.reloadData()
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
            let edited = events[idx].editedEvent(fromReplacementEvent: replaceEvent)
            events[idx] = edited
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

        // Jangan tampilkan event m.replace mentah sebagai bubble baru
        if event.isEditEvent() {
            applyEditReplacement(event)
            return
        }

        guard isDisplayableMessage(event) else { return }

        if let id = event.eventId, eventIds.contains(id) {
            if let existingIdx = events.firstIndex(where: { $0.eventId == id }) {
                events[existingIdx] = event
                tableView.reloadData()
            }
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
            scrollToBottom(animated: true)
        }
    }

    private func isDisplayableMessage(_ event: MXEvent) -> Bool {
        if event.eventType == .roomMessage {
            return true
        }
        if event.eventType == .roomEncrypted && event.decryptionError != nil {
            return true
        }
        return false
    }

    @objc private func handleLoadOlder() {
        paginateBackwards(count: 30, scrollToBottomOnFinish: false)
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

        timeline.paginate(count, direction: .backwards, onlyFromStore: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isPaginating = false
                let canMore = timeline.canPaginate(.backwards)
                self.loadOlderButton.setTitle(canMore ? "Muat pesan sebelumnya" : "Awal obrolan", for: .normal)
                self.loadOlderButton.isEnabled = canMore
                self.tableView.reloadData()
                if scrollToBottomOnFinish {
                    self.scrollToBottom(animated: false)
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
            MatrixService.shared.session?.aggregations?.replaceTextMessageEvent(
                editTarget,
                withTextMessage: trimmed,
                formattedText: nil,
                localEchoBlock: nil,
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
            ) { _ in }
        } else {
            room.sendTextMessage(trimmed, formattedText: nil, threadId: nil, localEcho: &localEcho) { _ in }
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
        contextLabel.text = "✏️ Mengedit pesan"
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

        var localEcho: MXEvent?
        room.sendVoiceMessage(
            localURL: url,
            mimeType: "audio/mp4",
            duration: durationMs,
            samples: nil,
            threadId: nil,
            localEcho: &localEcho
        ) { _ in }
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
        let sheet = UIAlertController(title: "Kirim Media", message: nil, preferredStyle: .actionSheet)
        if UIImagePickerController.isSourceTypeAvailable(.photoLibrary) {
            sheet.addAction(UIAlertAction(title: "Foto & Video dari Galeri", style: .default) { [weak self] _ in
                self?.openMediaPicker(source: .photoLibrary)
            })
        }
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: "Kamera (Foto / Video)", style: .default) { [weak self] _ in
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
        var localEcho: MXEvent?
        room.sendImage(
            data: data,
            size: image.size,
            mimeType: "image/jpeg",
            thumbnail: nil,
            blurhash: nil,
            threadId: nil,
            localEcho: &localEcho
        ) { _ in }
    }

    private func sendPickedVideo(at url: URL) {
        let thumb = generateVideoThumbnail(url: url)
        var localEcho: MXEvent?
        room.sendVideo(localURL: url, thumbnail: thumb, threadId: nil, localEcho: &localEcho) { _ in }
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

    // MARK: - Reaksi Emoji & Menu Pesan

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

    private func promptEmojiPicker(for event: MXEvent) {
        let sheet = UIAlertController(title: "Beri Reaksi", message: nil, preferredStyle: .actionSheet)
        for emoji in Self.quickReactions {
            sheet.addAction(UIAlertAction(title: emoji, style: .default) { [weak self] _ in
                self?.toggleReaction(emoji, on: event)
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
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

extension ChatRoomViewController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        updateTextViewHeight()
        updateActionButtonAppearance()
    }

    private func updateTextViewHeight() {
        let width = textView.bounds.width > 0 ? textView.bounds.width : 200
        let fitting = textView.sizeThatFits(CGSize(width: width, height: 110))
        let clamped = min(max(fitting.height, 38), 100)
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
           let agg = MatrixService.shared.session?.aggregations?.aggregatedReactions(onEvent: eventId, inRoom: room.roomId)?.aggregatedReactionsWithNonZeroCount() {
            reactions = agg.reactions
        } else {
            reactions = []
        }

        let isPlayingAudio = (event.eventId != nil && event.eventId == playingEventId)

        cell.configure(
            with: event,
            isOutgoing: isOutgoing,
            senderName: senderName,
            showDayHeader: showDayHeader,
            reactions: reactions,
            isPlayingAudio: isPlayingAudio,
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
                }
            )
        )
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: false)
        let event = events[indexPath.row]
        guard !event.isRedactedEvent() else { return }

        let myId = MatrixService.shared.session?.myUserId
        let isOutgoing = (event.sender == myId)
        let msgType = event.content?["msgtype"] as? String

        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Beri Reaksi Emoji", style: .default) { [weak self] _ in
            self?.promptEmojiPicker(for: event)
        })
        sheet.addAction(UIAlertAction(title: "Balas Pesan", style: .default) { [weak self] _ in
            self?.setReplyTarget(event)
        })
        if let body = event.content?["body"] as? String, !body.isEmpty {
            sheet.addAction(UIAlertAction(title: "Salin Teks", style: .default) { _ in
                UIPasteboard.general.string = body
            })
        }
        if isOutgoing && (msgType == "m.text" || msgType == "m.notice") {
            sheet.addAction(UIAlertAction(title: "Edit Pesan", style: .default) { [weak self] _ in
                self?.setEditTarget(event)
            })
        }
        if isOutgoing {
            sheet.addAction(UIAlertAction(title: "Hapus Pesan", style: .destructive) { [weak self] _ in
                self?.confirmDeleteMessage(event)
            })
        }
        sheet.addAction(UIAlertAction(title: "Batal", style: .cancel))
        present(sheet, animated: true)
    }
}

// MARK: - Bubble Pesan Lengkap (Foto, Voice Note, Video, Link Preview, Reaksi)

private struct MessageBubbleCallbacks {
    let onImageTap: (UIImage) -> Void
    let onViewOnceImageTap: () -> Void
    let onAudioTap: () -> Void
    let onVideoTap: () -> Void
    let onLinkTap: (URL) -> Void
    let onReactionTap: (String) -> Void
}

private final class MessageBubbleCell: UITableViewCell {
    static let reuseId = "MessageBubbleCell"

    private let dayPillLabel = UILabel()
    private var dayPillTopConstraint: NSLayoutConstraint?
    private var dayPillHeightConstraint: NSLayoutConstraint?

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

    private let metaLabel = UILabel()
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
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        bubbleView.layer.cornerRadius = 10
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

        // Link Preview Card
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
        bubbleStack.addArrangedSubview(metaLabel)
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
        callbacks: MessageBubbleCallbacks
    ) {
        self.callbacks = callbacks
        self.currentEventId = event.eventId
        self.loadedImage = nil
        self.detectedURL = nil
        self.mediaMode = .none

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

        bubbleView.backgroundColor = isOutgoing ? Theme.waOutgoingBubble : Theme.waIncomingBubble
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
        } else if event.eventType == .roomEncrypted && event.decryptionError != nil {
            messageLabel.isHidden = false
            messageLabel.text = "🔒 Pesan terenkripsi (verifikasi perangkat di Atur)"
            messageLabel.textColor = Theme.secondaryText
        } else {
            configureDecryptedContent(event, isPlayingAudio: isPlayingAudio)
        }

        configureReactions(reactions)

        let timeText = Theme.formatMessageTime(event.originServerTs)
        let editedTag = event.contentHasBeenEdited() ? "diedit · " : ""
        if isOutgoing {
            let statusSymbol: String
            switch event.sentState {
            case MXEventSentStateSent:
                statusSymbol = "✓✓"
            case MXEventSentStateFailed:
                statusSymbol = "⚠️"
            default:
                statusSymbol = "⏳"
            }
            metaLabel.text = "\(editedTag)\(timeText) \(statusSymbol)"
        } else {
            metaLabel.text = "\(editedTag)\(timeText)"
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

        // Teks biasa + deteksi pratinjau link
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
            btn.setTitleColor(item.myUserHasReacted ? Theme.waHeaderGreen : Theme.primaryText, for: .normal)
            btn.backgroundColor = item.myUserHasReacted ? Theme.waOutgoingBubble : .white
            btn.layer.cornerRadius = 11
            btn.layer.borderWidth = 0.5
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
