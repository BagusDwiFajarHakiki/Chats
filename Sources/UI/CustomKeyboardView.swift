import UIKit

final class CustomKeyboardView: UIView {
    enum LayoutMode {
        case qwerty
        case t9
        case symbols
        case emoji
    }

    var onInsertText: ((String) -> Void)?
    var onDeleteBackward: (() -> Void)?
    var onReplaceLastCharacter: ((String) -> Void)?
    var onReturn: (() -> Void)?
    var onShortcutBack: (() -> Void)?
    var onShortcutSettings: (() -> Void)?
    var onShortcutSelect: (() -> Void)?
    var onScrollUp: (() -> Void)?
    var onScrollDown: (() -> Void)?
    var onScrollDelta: ((CGFloat) -> Void)?
    var onToggleMode: ((LayoutMode) -> Void)?

    private var deleteRepeatTimer: Timer?
    private var isPanningScroll = false
    private var cachedEmojiScrollView: UIScrollView?
    private var hasTextInComposer = false
    private weak var sendKeyButton: UIButton?
    private let lDeleteButton = LShapedDeleteButton()
    private weak var lDeleteTopSpacer: UIView?
    private weak var lDeleteBottomSpacer: UIView?
    private let qwertyPopupView = UILabel()
    private let qwertyPopupIcon = UIImageView()
    private let t9PopupContainer = UIView()
    private let t9PopupBar = UIStackView()
    private var t9PopupChars: [String] = []
    private var t9PopupIndex = 0

    private var mode: LayoutMode
    private var previousTextMode: LayoutMode = .qwerty
    private var isInChat = false
    private var isShifted = false
    private let shortcutBar = UIStackView()
    private let keysContainer = UIStackView()

    // T9 multi-tap state
    private let qwertySymbolHints: [String: String] = [
        "q": "1", "w": "2", "e": "3", "r": "4", "t": "5",
        "y": "6", "u": "7", "i": "8", "o": "9", "p": "0",
        "a": "@", "s": "#", "d": "=", "f": "-", "g": "&",
        "h": "_", "j": "+", "k": "(", "l": ")",
        "z": "*", "x": "\"", "c": "'", "v": ":", "b": ";",
        "n": "!", "m": "?"
    ]
    private var lastT9Key: String?
    private var lastT9Index = 0
    private var lastT9Time: TimeInterval = 0
    private let t9Map: [String: String] = [
        "1": ".\"?()1",
        "2": "abc2",
        "3": "def3",
        "4": "ghi4",
        "5": "jkl5",
        "6": "mno6",
        "7": "pqrs7",
        "8": "tuv8",
        "9": "wxyz9",
        "0": " 0"
    ]

    init(initialMode: LayoutMode = .qwerty) {
        self.mode = initialMode
        // Taller BlackBerry-style height (214pt) for more comfortable typing on iPhone 5s
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 214))
        setupUI()
        rebuildKeys()
    }

    required init?(coder: NSCoder) {
        self.mode = .qwerty
        super.init(coder: coder)
        setupUI()
        rebuildKeys()
    }

    override var intrinsicContentSize: CGSize {
        return CGSize(width: UIView.noIntrinsicMetric, height: 214)
    }

    func setMode(_ newMode: LayoutMode) {
        guard mode != newMode else { return }
        if newMode == .emoji && mode != .emoji {
            previousTextMode = (mode == .t9) ? .t9 : .qwerty
        }
        mode = newMode
        lastT9Key = nil
        buildShortcutBar()
        rebuildKeys()
        if newMode == .qwerty || newMode == .t9 {
            onToggleMode?(newMode)
        }
    }

    func setInChatMode(_ inChat: Bool) {
        guard isInChat != inChat else { return }
        isInChat = inChat
        if !inChat && mode == .emoji {
            mode = previousTextMode
            rebuildKeys()
        }
        buildShortcutBar()
    }

    func setHasText(_ hasText: Bool) {
        hasTextInComposer = hasText
        sendKeyButton?.isEnabled = hasText
        sendKeyButton?.alpha = hasText ? 1.0 : 0.45
    }

    func applyTheme() {
        backgroundColor = Theme.isDark ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 209/255, green: 213/255, blue: 219/255, alpha: 1)
        t9PopupContainer.backgroundColor = Theme.cardBackground
        cachedEmojiScrollView = nil
        buildShortcutBar()
        rebuildKeys()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        keysContainer.layoutIfNeeded()
        updateLDeleteGeometry()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    private func setupUI() {
        autoresizingMask = [.flexibleWidth]
        backgroundColor = Theme.isDark ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 209/255, green: 213/255, blue: 219/255, alpha: 1)

        shortcutBar.axis = .horizontal
        shortcutBar.spacing = 4
        shortcutBar.distribution = .fillEqually
        shortcutBar.translatesAutoresizingMaskIntoConstraints = false

        keysContainer.axis = .vertical
        keysContainer.spacing = 5
        keysContainer.distribution = .fillEqually
        keysContainer.translatesAutoresizingMaskIntoConstraints = false

        addSubview(shortcutBar)
        addSubview(keysContainer)

        lDeleteButton.isHidden = true
        lDeleteButton.onTap = { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onDeleteBackward?()
        }
        let lDelLP = UILongPressGestureRecognizer(target: self, action: #selector(handleDeleteLongPress(_:)))
        lDelLP.minimumPressDuration = 0.35
        lDeleteButton.addGestureRecognizer(lDelLP)
        keysContainer.addSubview(lDeleteButton)

        t9PopupContainer.isHidden = true
        t9PopupContainer.backgroundColor = Theme.cardBackground
        t9PopupContainer.layer.cornerRadius = 20
        t9PopupContainer.layer.shadowOpacity = 0
        t9PopupContainer.translatesAutoresizingMaskIntoConstraints = false

        t9PopupBar.axis = .horizontal
        t9PopupBar.spacing = 6
        t9PopupBar.distribution = .equalCentering
        t9PopupBar.alignment = .center
        t9PopupBar.layoutMargins = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
        t9PopupBar.isLayoutMarginsRelativeArrangement = true
        t9PopupBar.translatesAutoresizingMaskIntoConstraints = false

        t9PopupContainer.addSubview(t9PopupBar)
        addSubview(t9PopupContainer)
        NSLayoutConstraint.activate([
            t9PopupContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            t9PopupContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -56),
            t9PopupContainer.topAnchor.constraint(equalTo: topAnchor, constant: -54),
            t9PopupContainer.heightAnchor.constraint(equalToConstant: 40),

            t9PopupBar.topAnchor.constraint(equalTo: t9PopupContainer.topAnchor),
            t9PopupBar.bottomAnchor.constraint(equalTo: t9PopupContainer.bottomAnchor),
            t9PopupBar.leadingAnchor.constraint(equalTo: t9PopupContainer.leadingAnchor),
            t9PopupBar.trailingAnchor.constraint(equalTo: t9PopupContainer.trailingAnchor)
        ])

        qwertyPopupView.isHidden = true
        qwertyPopupView.textAlignment = .center
        qwertyPopupView.font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        qwertyPopupView.textColor = .white
        qwertyPopupView.backgroundColor = Theme.waTealGreen
        qwertyPopupView.layer.cornerRadius = 17
        qwertyPopupView.clipsToBounds = true
        qwertyPopupView.frame = CGRect(x: 0, y: 0, width: 34, height: 34)
        qwertyPopupIcon.frame = CGRect(x: 8, y: 8, width: 18, height: 18)
        qwertyPopupIcon.contentMode = .scaleAspectFit
        qwertyPopupIcon.isHidden = true
        qwertyPopupView.addSubview(qwertyPopupIcon)
        addSubview(qwertyPopupView)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleKeyboardPan(_:)))
        pan.cancelsTouchesInView = false
        addGestureRecognizer(pan)

        NSLayoutConstraint.activate([
            shortcutBar.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            shortcutBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            shortcutBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            shortcutBar.heightAnchor.constraint(equalToConstant: 28),

            keysContainer.topAnchor.constraint(equalTo: shortcutBar.bottomAnchor, constant: 5),
            keysContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            keysContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            keysContainer.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        ])

        buildShortcutBar()
    }

    @objc private func handleKeyboardPan(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .began {
            isPanningScroll = false
        } else if gesture.state == .changed {
            let dy = gesture.translation(in: self).y
            if let onScrollDelta = onScrollDelta {
                // Ambang 22pt agar ketikan cepat/diagonal di QWERTY tidak salah dianggap scroll
                if isPanningScroll || abs(dy) > 22 {
                    isPanningScroll = true
                    gesture.setTranslation(.zero, in: self)
                    onScrollDelta(dy)
                }
            } else if dy < -24 {
                isPanningScroll = true
                gesture.setTranslation(.zero, in: self)
                onScrollUp?()
            } else if dy > 24 {
                isPanningScroll = true
                gesture.setTranslation(.zero, in: self)
                onScrollDown?()
            }
        } else if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            isPanningScroll = false
        }
    }

    @objc private func handleDeleteLongPress(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began {
            onDeleteBackward?()
            deleteRepeatTimer?.invalidate()
            deleteRepeatTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                self?.onDeleteBackward?()
            }
        } else if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            deleteRepeatTimer?.invalidate()
            deleteRepeatTimer = nil
        }
    }

    @objc private func handleStarLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        setMode(mode == .t9 ? .qwerty : .t9)
        buildShortcutBar()
    }

    @objc private func handleT9DigitLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let btn = gesture.view as? UIButton,
              let firstChar = btn.title(for: .normal)?.first,
              let chars = t9Map[String(firstChar)], !chars.isEmpty else { return }
        let list = Array(chars).map { isShifted ? String($0).uppercased() : String($0) }

        if gesture.state == .began {
            t9PopupChars = list
            t9PopupIndex = 0
            t9PopupBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (idx, ch) in list.enumerated() {
                let lbl = UILabel()
                lbl.text = ch == " " ? "␣" : ch
                lbl.textAlignment = .center
                lbl.font = UIFont.systemFont(ofSize: 16, weight: .semibold)
                lbl.translatesAutoresizingMaskIntoConstraints = false
                lbl.widthAnchor.constraint(equalToConstant: 30).isActive = true
                lbl.heightAnchor.constraint(equalToConstant: 30).isActive = true
                lbl.layer.cornerRadius = 15
                lbl.clipsToBounds = true
                lbl.backgroundColor = idx == 0 ? Theme.waTealGreen : .clear
                lbl.textColor = idx == 0 ? .white : (Theme.isDark ? .white : .black)
                t9PopupBar.addArrangedSubview(lbl)
            }
            t9PopupContainer.backgroundColor = Theme.cardBackground
            t9PopupContainer.isHidden = false
            bringSubviewToFront(t9PopupContainer)
        } else if gesture.state == .changed {
            let loc = gesture.location(in: t9PopupBar)
            let w = max(1, t9PopupBar.bounds.width)
            let idx = min(max(0, Int((loc.x / w) * CGFloat(t9PopupChars.count))), t9PopupChars.count - 1)
            if idx != t9PopupIndex {
                t9PopupIndex = idx
                for (i, v) in t9PopupBar.arrangedSubviews.enumerated() {
                    if let lbl = v as? UILabel {
                        lbl.backgroundColor = i == idx ? Theme.waTealGreen : .clear
                        lbl.textColor = i == idx ? .white : (Theme.isDark ? .white : .black)
                    }
                }
            }
        } else if gesture.state == .ended {
            t9PopupContainer.isHidden = true
            if t9PopupIndex < t9PopupChars.count {
                onInsertText?(t9PopupChars[t9PopupIndex])
            }
            t9PopupChars = []
        } else if gesture.state == .cancelled || gesture.state == .failed {
            t9PopupContainer.isHidden = true
            t9PopupChars = []
        }
    }

    @objc private func handleOkLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        let next: LayoutMode = (mode == .t9 || (mode == .emoji && previousTextMode == .t9)) ? .qwerty : .t9
        setMode(next)
    }

    @objc private func handleEmojiLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        setMode(mode == .emoji ? previousTextMode : .emoji)
    }

    @objc private func handleShiftLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        isShifted.toggle()
        rebuildKeys()
    }

    private func buildShortcutBar() {
        shortcutBar.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let backBtn = makeShortcutButton(title: "←") { [weak self] in
            guard let self = self else { return }
            if self.mode == .emoji {
                self.setMode(self.previousTextMode)
            } else {
                self.onShortcutBack?()
            }
        }
        backBtn.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        let okBtn = makeShortcutButton(title: "OK") { [weak self] in
            self?.onShortcutSelect?()
        }
        let okLP = UILongPressGestureRecognizer(target: self, action: #selector(handleOkLongPress(_:)))
        okLP.minimumPressDuration = 0.45
        okBtn.addGestureRecognizer(okLP)

        let rightBtn: UIButton
        if isInChat {
            rightBtn = makeShortcutButton(title: "") { [weak self] in
                guard let self = self else { return }
                if self.mode == .emoji {
                    self.setMode(self.previousTextMode)
                }
            }
            let emojiColor: UIColor = Theme.isDark ? .white : Theme.waTealGreen
            rightBtn.setImage(IconFactory.smiley(size: 16, color: emojiColor).withRenderingMode(.alwaysOriginal), for: .normal)
            rightBtn.tintColor = emojiColor
            let emojiLP = UILongPressGestureRecognizer(target: self, action: #selector(handleEmojiLongPress(_:)))
            emojiLP.minimumPressDuration = 0.30
            rightBtn.addGestureRecognizer(emojiLP)
        } else {
            rightBtn = makeShortcutButton(title: "") { [weak self] in
                self?.onShortcutSettings?()
            }
            let gearColor: UIColor = Theme.isDark ? .white : Theme.waTealGreen
            rightBtn.setImage(IconFactory.gear(size: 16, color: gearColor), for: .normal)
            rightBtn.tintColor = gearColor
        }

        [backBtn, okBtn, rightBtn].forEach { shortcutBar.addArrangedSubview($0) }
    }

    private func makeShortcutButton(title: String, action: @escaping () -> Void) -> UIButton {
        let btn = ActionButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        btn.setTitleColor(Theme.isDark ? .white : Theme.waTealGreen, for: .normal)
        btn.backgroundColor = Theme.isDark ? UIColor(white: 0.22, alpha: 1) : UIColor(white: 1.0, alpha: 0.85)
        btn.layer.cornerRadius = 6
        btn.onTap = action
        return btn
    }

    private func rebuildKeys() {
        UIView.performWithoutAnimation {
            lDeleteTopSpacer = nil
            lDeleteBottomSpacer = nil
            lDeleteButton.isHidden = true
            sendKeyButton = nil
            keysContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
            switch mode {
            case .qwerty:
                buildQwertyRows()
            case .t9:
                buildT9Rows()
            case .symbols:
                buildSymbolRows()
            case .emoji:
                buildEmojiRows()
            }
            keysContainer.layoutIfNeeded()
            updateLDeleteGeometry()
        }
    }

    private func updateLDeleteGeometry() {
        guard (mode == .qwerty || mode == .symbols),
              let topSpacer = lDeleteTopSpacer,
              let bottomSpacer = lDeleteBottomSpacer,
              topSpacer.superview != nil,
              bottomSpacer.superview != nil else {
            lDeleteButton.isHidden = true
            return
        }
        let topRect = topSpacer.convert(topSpacer.bounds, to: keysContainer)
        let bottomRect = bottomSpacer.convert(bottomSpacer.bounds, to: keysContainer)
        guard topRect.width > 8, bottomRect.width > 8, bottomRect.height > 8 else {
            lDeleteButton.isHidden = true
            return
        }
        let unionFrame = topRect.union(bottomRect)
        lDeleteButton.frame = unionFrame
        let localTop = CGRect(
            x: topRect.minX - unionFrame.minX,
            y: topRect.minY - unionFrame.minY,
            width: topRect.width,
            height: topRect.height
        )
        let localBottom = CGRect(
            x: bottomRect.minX - unionFrame.minX,
            y: bottomRect.minY - unionFrame.minY,
            width: bottomRect.width,
            height: bottomRect.height
        )
        let fill = Theme.isDark
            ? UIColor(white: 0.20, alpha: 1)
            : UIColor(red: 173/255, green: 179/255, blue: 188/255, alpha: 1)
        let highlight = Theme.isDark
            ? UIColor(white: 0.34, alpha: 1)
            : UIColor(red: 145/255, green: 152/255, blue: 162/255, alpha: 1)
        let iconColor: UIColor = Theme.isDark ? .white : .black
        lDeleteButton.configure(
            topRect: localTop,
            bottomRect: localBottom,
            fillColor: fill,
            highlightColor: highlight,
            iconColor: iconColor
        )
        lDeleteButton.isHidden = false
        keysContainer.bringSubviewToFront(lDeleteButton)
    }

    private func buildEmojiRows() {
        if let cached = cachedEmojiScrollView {
            keysContainer.addArrangedSubview(cached)
            return
        }
        let rows = [
            // Wajah (iOS 12 supported)
            ["😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂"],
            ["🙂", "🙃", "😉", "😊", "😇", "😍", "😘", "😗"],
            ["😚", "😙", "😋", "😛", "😜", "🤪", "😝", "🤑"],
            ["🤗", "🤭", "🤫", "🤔", "🤐", "🤨", "😐", "😑"],
            ["🥰", "🥳", "🥵", "🥶", "🥺", "😶", "😏", "😒"],
            ["🙄", "😬", "🤥", "😌", "😔", "🥴", "😈", "👿"],
            ["😪", "🤤", "😴", "😷", "🤒", "🤕", "🤢", "🤮"],
            ["🤧", "😵", "🤯", "🤠", "😎", "🤓", "🧐", "😕"],
            ["😟", "🙁", "😮", "😯", "😲", "😳", "😦", "😧"],
            ["😨", "😰", "😥", "😢", "😭", "😱", "😖", "😣"],
            ["😞", "😓", "😩", "😫", "😤", "😡", "😠", "🤬"],
            // Tangan (iOS 12 supported)
            ["👍", "👎", "👌", "✌️", "🤞", "🤟", "🤘", "🤙"],
            ["👈", "👉", "👆", "👇", "☝️", "✋", "🤚", "🖐️"],
            ["👋", "👏", "🙌", "👐", "🤲", "🤝", "🙏", "💪"],
            ["✊", "👊", "🤛", "🤜", "✍️", "💅", "🤳", "🖕"]
        ]
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = true
        let content = UIStackView()
        content.axis = .vertical
        content.spacing = 4
        content.distribution = .fillEqually
        content.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 2.5
            stack.distribution = .fillEqually
            stack.heightAnchor.constraint(equalToConstant: 32).isActive = true
            for emoji in row {
                let btn = makeKey(title: emoji, fontSize: 19) { [weak self] in
                    guard let self = self, !self.isPanningScroll else { return }
                    self.onInsertText?(emoji)
                }
                stack.addArrangedSubview(btn)
            }
            content.addArrangedSubview(stack)
        }
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: scroll.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.widthAnchor)
        ])
        cachedEmojiScrollView = scroll
        keysContainer.addArrangedSubview(scroll)
    }

    @objc private func handleQwertySymbolLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let btn = gesture.view as? UIButton,
              let key = btn.accessibilityIdentifier,
              let symbol = qwertySymbolHints[key] else { return }
        if gesture.state == .began {
            let rect = btn.convert(btn.bounds, to: self)
            qwertyPopupIcon.isHidden = true
            qwertyPopupView.text = symbol
            qwertyPopupView.center = CGPoint(x: rect.midX, y: rect.minY - 22)
            qwertyPopupView.isHidden = false
            bringSubviewToFront(qwertyPopupView)
        } else if gesture.state == .ended {
            qwertyPopupView.isHidden = true
            onInsertText?(symbol)
        } else if gesture.state == .cancelled || gesture.state == .failed {
            qwertyPopupView.isHidden = true
        }
    }

    private func buildQwertyRows() {
        let rows = [
            ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"],
            ["a", "s", "d", "f", "g", "h", "j", "k", "l"],
            ["z", "x", "c", "v", "b", "n", "m"]
        ]
        for (idx, row) in rows.enumerated() {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 2.5
            stack.distribution = .fillEqually
            if idx == 2 {
                let shiftColor: UIColor = Theme.isDark ? .white : .black
                let shift = makeSpecialKey(title: "", widthMultiplier: 1.2) { [weak self] in
                    self?.isShifted.toggle()
                    self?.rebuildKeys()
                }
                shift.setImage(IconFactory.shift(filled: isShifted, size: 16, color: shiftColor).withRenderingMode(.alwaysOriginal), for: .normal)
                stack.addArrangedSubview(shift)
            }
            for ch in row {
                let display = isShifted ? ch.uppercased() : ch
                let keyBtn = makeKey(title: display) { [weak self] in
                    guard let self = self, !self.isPanningScroll else { return }
                    self.onInsertText?(display)
                    if self.isShifted {
                        self.isShifted = false
                        self.rebuildKeys()
                    }
                }
                keyBtn.accessibilityIdentifier = ch
                if let hint = qwertySymbolHints[ch] {
                    let hintLbl = UILabel()
                    hintLbl.text = hint
                    hintLbl.font = UIFont.systemFont(ofSize: 8.5, weight: .medium)
                    hintLbl.textColor = Theme.isDark ? UIColor(white: 0.72, alpha: 1) : UIColor(white: 0.42, alpha: 1)
                    hintLbl.translatesAutoresizingMaskIntoConstraints = false
                    hintLbl.isUserInteractionEnabled = false
                    keyBtn.addSubview(hintLbl)
                    NSLayoutConstraint.activate([
                        hintLbl.topAnchor.constraint(equalTo: keyBtn.topAnchor, constant: 2),
                        hintLbl.trailingAnchor.constraint(equalTo: keyBtn.trailingAnchor, constant: -3)
                    ])
                    let symLP = UILongPressGestureRecognizer(target: self, action: #selector(handleQwertySymbolLongPress(_:)))
                    symLP.minimumPressDuration = 0.38
                    keyBtn.addGestureRecognizer(symLP)
                }
                stack.addArrangedSubview(keyBtn)
            }
            if idx == 2 {
                let topSpacer = UIView()
                topSpacer.isUserInteractionEnabled = false
                topSpacer.backgroundColor = .clear
                lDeleteTopSpacer = topSpacer
                stack.addArrangedSubview(topSpacer)
            }
            keysContainer.addArrangedSubview(stack)
        }
        keysContainer.addArrangedSubview(buildBottomRow())
    }

    private func buildSymbolRows() {
        let rows = [
            ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
            ["@", "#", "=", "-", "&", "_", "+", "(", ")"],
            ["*", "\"", "'", ":", ";", "!", "?"]
        ]
        for (idx, row) in rows.enumerated() {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 2.5
            stack.distribution = .fillEqually
            if idx == 2 {
                let shiftColor: UIColor = Theme.isDark ? .white : .black
                let shift = makeSpecialKey(title: "", widthMultiplier: 1.0) { [weak self] in
                    self?.setMode(.qwerty)
                }
                shift.setImage(IconFactory.shift(filled: false, size: 16, color: shiftColor).withRenderingMode(.alwaysOriginal), for: .normal)
                stack.addArrangedSubview(shift)
            }
            for ch in row {
                stack.addArrangedSubview(makeKey(title: ch) { [weak self] in
                    self?.onInsertText?(ch)
                })
            }
            if idx == 2 {
                let topSpacer = UIView()
                topSpacer.isUserInteractionEnabled = false
                topSpacer.backgroundColor = .clear
                lDeleteTopSpacer = topSpacer
                stack.addArrangedSubview(topSpacer)
            }
            keysContainer.addArrangedSubview(stack)
        }
        keysContainer.addArrangedSubview(buildBottomRow())
    }

    @objc private func handleDotLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        lastT9Key = nil
        onInsertText?(".")
    }

    private func buildT9Rows() {
        let rows: [[(String, String)]] = [
            [("1", ".\"?()"), ("2", "abc"), ("3", "def")],
            [("4", "ghi"), ("5", "jkl"), ("6", "mno")],
            [("7", "pqrs"), ("8", "tuv"), ("9", "wxyz")],
            [(",", ""), ("0", "␣"), (".", "")]
        ]
        for row in rows {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 5
            stack.distribution = .fillEqually
            for (digit, sub) in row {
                let shownSub = (!sub.isEmpty && digit != "1" && digit != "0" && isShifted) ? sub.uppercased() : sub
                let title = shownSub.isEmpty ? digit : "\(digit) \(shownSub)"
                let keyBtn = makeKey(title: title, fontSize: shownSub.isEmpty ? 18 : 15) { [weak self] in
                    guard let self = self, !self.isPanningScroll else { return }
                    if digit == "," {
                        self.lastT9Key = nil
                        self.onInsertText?(",")
                    } else if digit == "." {
                        self.lastT9Key = nil
                        self.onDeleteBackward?()
                    } else {
                        self.handleT9Tap(digit: digit)
                    }
                }
                let textColor: UIColor = Theme.isDark ? .white : .black
                if digit == "," {
                    let attr = NSMutableAttributedString()
                    let att = NSTextAttachment()
                    att.image = IconFactory.shift(filled: isShifted, size: 14, color: textColor).withRenderingMode(.alwaysOriginal)
                    att.bounds = CGRect(x: 0, y: -2, width: 14, height: 14)
                    attr.append(NSAttributedString(attachment: att))
                    attr.append(NSAttributedString(string: " ,", attributes: [
                        .font: UIFont.systemFont(ofSize: 18, weight: .regular),
                        .foregroundColor: textColor
                    ]))
                    keyBtn.setAttributedTitle(attr, for: .normal)
                    let shiftLP = UILongPressGestureRecognizer(target: self, action: #selector(handleShiftLongPress(_:)))
                    shiftLP.minimumPressDuration = 0.35
                    keyBtn.addGestureRecognizer(shiftLP)
                } else if digit == "." {
                    keyBtn.setTitle("⌫", for: .normal)
                    keyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 20, weight: .regular)
                    keyBtn.setTitleColor(textColor, for: .normal)
                    let delLP = UILongPressGestureRecognizer(target: self, action: #selector(handleDeleteLongPress(_:)))
                    delLP.minimumPressDuration = 0.35
                    keyBtn.addGestureRecognizer(delLP)
                } else {
                    let popLP = UILongPressGestureRecognizer(target: self, action: #selector(handleT9DigitLongPress(_:)))
                    popLP.minimumPressDuration = 0.32
                    keyBtn.addGestureRecognizer(popLP)
                }
                stack.addArrangedSubview(keyBtn)
            }
            keysContainer.addArrangedSubview(stack)
        }
    }

    private func handleT9Tap(digit: String) {
        guard let chars = t9Map[digit], !chars.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let list = Array(chars)
        if lastT9Key == digit && (now - lastT9Time) < 0.75 {
            lastT9Index = (lastT9Index + 1) % list.count
            let raw = String(list[lastT9Index])
            let out = isShifted ? raw.uppercased() : raw
            onReplaceLastCharacter?(out)
        } else {
            lastT9Key = digit
            lastT9Index = 0
            let raw = String(list[0])
            let out = isShifted ? raw.uppercased() : raw
            onInsertText?(out)
        }
        lastT9Time = now
    }

    private func buildBottomRow() -> UIStackView {
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 2.5
        stack.distribution = .fill

        let symTitle = (mode == .symbols) ? "ABC" : "123"
        let sym = makeSpecialKey(title: symTitle, widthMultiplier: 1.0) { [weak self] in
            guard let self = self else { return }
            self.setMode(self.mode == .symbols ? .qwerty : .symbols)
        }
        let emojiBtn = makeSpecialKey(title: ",", widthMultiplier: 1.0) { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onInsertText?(",")
        }
        emojiBtn.titleLabel?.font = UIFont.systemFont(ofSize: 17, weight: .semibold)

        let space = makeKey(title: "Spasi", fontSize: 13) { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onInsertText?(" ")
        }
        let dot = makeKey(title: ".", fontSize: 17) { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onInsertText?(".")
        }
        let bottomSpacer = UIView()
        bottomSpacer.isUserInteractionEnabled = false
        bottomSpacer.backgroundColor = .clear
        lDeleteBottomSpacer = bottomSpacer

        stack.addArrangedSubview(sym)
        stack.addArrangedSubview(emojiBtn)
        stack.addArrangedSubview(space)
        stack.addArrangedSubview(dot)
        stack.addArrangedSubview(bottomSpacer)

        sym.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.14).isActive = true
        emojiBtn.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.11).isActive = true
        space.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.39).isActive = true
        dot.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.11).isActive = true
        return stack
    }

    private func makeKey(title: String, fontSize: CGFloat = 17, action: @escaping () -> Void) -> UIButton {
        let btn = ActionButton(type: .custom)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
        btn.setTitleColor(Theme.isDark ? .white : .black, for: .normal)
        btn.normalBackgroundColor = Theme.isDark ? UIColor(white: 0.28, alpha: 1) : .white
        btn.highlightedBackgroundColor = Theme.isDark ? UIColor(white: 0.44, alpha: 1) : UIColor(red: 215/255, green: 220/255, blue: 226/255, alpha: 1)
        btn.backgroundColor = btn.normalBackgroundColor
        btn.layer.cornerRadius = 5
        btn.onTap = action
        return btn
    }

    private func makeSpecialKey(title: String, widthMultiplier: CGFloat, action: @escaping () -> Void) -> UIButton {
        let btn = ActionButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        btn.setTitleColor(Theme.isDark ? .white : .black, for: .normal)
        btn.backgroundColor = Theme.isDark ? UIColor(white: 0.20, alpha: 1) : UIColor(red: 173/255, green: 179/255, blue: 188/255, alpha: 1)
        btn.layer.cornerRadius = 5
        btn.onTap = action
        return btn
    }
}

private final class LShapedDeleteButton: UIControl {
    var onTap: (() -> Void)?

    private let shapeLayer = CAShapeLayer()
    private let iconLabel = UILabel()
    private var currentPath = UIBezierPath()
    private var fillColor: UIColor = UIColor(white: 0.20, alpha: 1)
    private var highlightColor: UIColor = UIColor(white: 0.34, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        layer.addSublayer(shapeLayer)
        iconLabel.text = "⌫"
        iconLabel.font = UIFont.systemFont(ofSize: 19, weight: .regular)
        iconLabel.textAlignment = .center
        iconLabel.isUserInteractionEnabled = false
        addSubview(iconLabel)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        layer.addSublayer(shapeLayer)
        iconLabel.text = "⌫"
        iconLabel.font = UIFont.systemFont(ofSize: 19, weight: .regular)
        iconLabel.textAlignment = .center
        iconLabel.isUserInteractionEnabled = false
        addSubview(iconLabel)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    override var isHighlighted: Bool {
        didSet {
            shapeLayer.fillColor = (isHighlighted ? highlightColor : fillColor).cgColor
        }
    }

    func configure(
        topRect: CGRect,
        bottomRect: CGRect,
        fillColor: UIColor,
        highlightColor: UIColor,
        iconColor: UIColor
    ) {
        self.fillColor = fillColor
        self.highlightColor = highlightColor
        iconLabel.textColor = iconColor

        let xTopLeft = topRect.minX
        let xBotLeft = bottomRect.minX
        let xRight = max(topRect.maxX, bottomRect.maxX)
        let yTop = topRect.minY
        let yMid = bottomRect.minY
        let yBottom = bottomRect.maxY

        let path: UIBezierPath
        if xBotLeft < xTopLeft - 2 {
            let maxR = min(topRect.width, bottomRect.height, xTopLeft - xBotLeft) * 0.5
            let r = max(0, min(5, maxR))
            let p0 = CGPoint(x: xTopLeft, y: yTop)
            let p1 = CGPoint(x: xRight, y: yTop)
            let p2 = CGPoint(x: xRight, y: yBottom)
            let p3 = CGPoint(x: xBotLeft, y: yBottom)
            let p4 = CGPoint(x: xBotLeft, y: yMid)
            let p5 = CGPoint(x: xTopLeft, y: yMid)
            let cgPath = CGMutablePath()
            cgPath.move(to: CGPoint(x: xTopLeft, y: (yTop + yMid) * 0.5))
            cgPath.addArc(tangent1End: p0, tangent2End: p1, radius: r)
            cgPath.addArc(tangent1End: p1, tangent2End: p2, radius: r)
            cgPath.addArc(tangent1End: p2, tangent2End: p3, radius: r)
            cgPath.addArc(tangent1End: p3, tangent2End: p4, radius: r)
            cgPath.addArc(tangent1End: p4, tangent2End: p5, radius: r)
            cgPath.addArc(tangent1End: p5, tangent2End: p0, radius: r)
            cgPath.closeSubpath()
            path = UIBezierPath(cgPath: cgPath)
        } else {
            path = UIBezierPath(roundedRect: CGRect(x: xBotLeft, y: yTop, width: xRight - xBotLeft, height: yBottom - yTop), cornerRadius: 5)
        }

        currentPath = path
        shapeLayer.frame = bounds
        shapeLayer.path = path.cgPath
        shapeLayer.fillColor = (isHighlighted ? highlightColor : fillColor).cgColor

        iconLabel.frame = CGRect(x: 0, y: 0, width: 32, height: 28)
        iconLabel.center = CGPoint(x: bottomRect.midX, y: bottomRect.midY)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point) else { return false }
        return currentPath.contains(point)
    }

    @objc private func didTap() {
        onTap?()
    }
}

private final class ActionButton: UIButton {
    var onTap: (() -> Void)?
    var normalBackgroundColor: UIColor?
    var highlightedBackgroundColor: UIColor?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    override var isHighlighted: Bool {
        didSet {
            if let normal = normalBackgroundColor, let highlighted = highlightedBackgroundColor {
                backgroundColor = isHighlighted ? highlighted : normal
            }
        }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        // Perluas area tekan secara tak terlihat agar celah antar tombol tetap responsif
        let expanded = bounds.insetBy(dx: -1.5, dy: -2.0)
        return expanded.contains(point)
    }

    @objc private func didTap() {
        onTap?()
    }
}
