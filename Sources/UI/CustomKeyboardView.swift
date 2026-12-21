import UIKit

final class CustomKeyboardView: UIView {
    enum LayoutMode {
        case qwerty
        case t9
        case symbols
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
    var onToggleMode: ((LayoutMode) -> Void)?

    private var deleteRepeatTimer: Timer?
    private var isPanningScroll = false

    private var mode: LayoutMode
    private var isShifted = false
    private let shortcutBar = UIStackView()
    private let keysContainer = UIStackView()

    // T9 multi-tap state
    private var lastT9Key: String?
    private var lastT9Index = 0
    private var lastT9Time: TimeInterval = 0
    private let t9Map: [String: String] = [
        "1": ".,?!@1",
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
        // Compact height tailored for iPhone 5s 4-inch screen (saves space vs 216pt+ Gboard)
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 186))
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
        return CGSize(width: UIView.noIntrinsicMetric, height: 186)
    }

    func setMode(_ newMode: LayoutMode) {
        guard mode != newMode else { return }
        mode = newMode
        lastT9Key = nil
        rebuildKeys()
        onToggleMode?(newMode)
    }

    func applyTheme() {
        backgroundColor = Theme.isDark ? UIColor(white: 0.12, alpha: 1) : UIColor(red: 209/255, green: 213/255, blue: 219/255, alpha: 1)
        rebuildKeys()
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
            if dy < -26 {
                isPanningScroll = true
                gesture.setTranslation(.zero, in: self)
                onScrollDown?()
            } else if dy > 26 {
                isPanningScroll = true
                gesture.setTranslation(.zero, in: self)
                onScrollUp?()
            }
        } else if gesture.state == .ended || gesture.state == .cancelled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.isPanningScroll = false
            }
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

    private func buildShortcutBar() {
        shortcutBar.arrangedSubviews.forEach { $0.removeFromSuperview() }

        let backBtn = makeShortcutButton(title: "←") { [weak self] in
            self?.onShortcutBack?()
        }
        let okBtn = makeShortcutButton(title: "OK") { [weak self] in
            self?.onShortcutSelect?()
        }
        let settingsBtn = makeShortcutButton(title: "⚙") { [weak self] in
            self?.onShortcutSettings?()
        }

        [backBtn, okBtn, settingsBtn].forEach { shortcutBar.addArrangedSubview($0) }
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
        keysContainer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        switch mode {
        case .qwerty:
            buildQwertyRows()
        case .t9:
            buildT9Rows()
        case .symbols:
            buildSymbolRows()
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
            stack.spacing = 4
            stack.distribution = .fillEqually
            if idx == 2 {
                let shift = makeSpecialKey(title: isShifted ? "⇧" : "↑", widthMultiplier: 1.2) { [weak self] in
                    self?.isShifted.toggle()
                    self?.rebuildKeys()
                }
                stack.addArrangedSubview(shift)
            }
            for ch in row {
                let display = isShifted ? ch.uppercased() : ch
                stack.addArrangedSubview(makeKey(title: display) { [weak self] in
                    guard let self = self else { return }
                    self.onInsertText?(display)
                    if self.isShifted {
                        self.isShifted = false
                        self.rebuildKeys()
                    }
                })
            }
            if idx == 2 {
                let del = makeSpecialKey(title: "⌫", widthMultiplier: 1.2) { [weak self] in
                    self?.onDeleteBackward?()
                }
                let delLP = UILongPressGestureRecognizer(target: self, action: #selector(handleDeleteLongPress(_:)))
                delLP.minimumPressDuration = 0.35
                del.addGestureRecognizer(delLP)
                stack.addArrangedSubview(del)
            }
            keysContainer.addArrangedSubview(stack)
        }
        keysContainer.addArrangedSubview(buildBottomRow())
    }

    private func buildSymbolRows() {
        let rows = [
            ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"],
            ["-", "/", ":", ";", "(", ")", "Rp", "&", "@", "\""],
            [".", ",", "?", "!", "'", "_", "#", "*"]
        ]
        for (idx, row) in rows.enumerated() {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 4
            stack.distribution = .fillEqually
            for ch in row {
                stack.addArrangedSubview(makeKey(title: ch) { [weak self] in
                    self?.onInsertText?(ch)
                })
            }
            if idx == 2 {
                stack.addArrangedSubview(makeSpecialKey(title: "⌫", widthMultiplier: 1.0) { [weak self] in
                    self?.onDeleteBackward?()
                })
            }
            keysContainer.addArrangedSubview(stack)
        }
        keysContainer.addArrangedSubview(buildBottomRow())
    }

    private func buildT9Rows() {
        let rows: [[(String, String)]] = [
            [("1", ".,?"), ("2", "abc"), ("3", "def")],
            [("4", "ghi"), ("5", "jkl"), ("6", "mno")],
            [("7", "pqrs"), ("8", "tuv"), ("9", "wxyz")],
            [("*", isShifted ? "⇧" : "↑"), ("0", "␣"), ("#", "⌫")]
        ]
        for row in rows {
            let stack = UIStackView()
            stack.axis = .horizontal
            stack.spacing = 5
            stack.distribution = .fillEqually
            for (digit, sub) in row {
                let title = "\(digit) \(sub)"
                let keyBtn = makeKey(title: title, fontSize: 15) { [weak self] in
                    guard let self = self, !self.isPanningScroll else { return }
                    if digit == "*" {
                        self.isShifted.toggle()
                        self.rebuildKeys()
                    } else if digit == "#" {
                        self.lastT9Key = nil
                        self.onDeleteBackward?()
                    } else {
                        self.handleT9Tap(digit: digit)
                    }
                }
                if digit == "*" {
                    let starLP = UILongPressGestureRecognizer(target: self, action: #selector(handleStarLongPress(_:)))
                    starLP.minimumPressDuration = 0.45
                    keyBtn.addGestureRecognizer(starLP)
                } else if digit == "#" {
                    let delLP = UILongPressGestureRecognizer(target: self, action: #selector(handleDeleteLongPress(_:)))
                    delLP.minimumPressDuration = 0.35
                    keyBtn.addGestureRecognizer(delLP)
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
        stack.spacing = 4
        stack.distribution = .fillProportionally

        let symTitle = (mode == .symbols) ? "ABC" : "123"
        let sym = makeSpecialKey(title: symTitle, widthMultiplier: 1.0) { [weak self] in
            guard let self = self else { return }
            self.setMode(self.mode == .symbols ? .qwerty : .symbols)
        }
        let t9Btn = makeSpecialKey(title: "T9", widthMultiplier: 1.0) { [weak self] in
            self?.setMode(.t9)
        }
        let space = makeKey(title: "Spasi", fontSize: 13) { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onInsertText?(" ")
        }
        let dot = makeKey(title: ".", fontSize: 16) { [weak self] in
            guard let self = self, !self.isPanningScroll else { return }
            self.onInsertText?(".")
        }
        let send = makeSpecialKey(title: "Kirim", widthMultiplier: 1.0) { [weak self] in
            self?.onReturn?()
        }
        send.backgroundColor = Theme.waTealGreen
        send.setTitleColor(.white, for: .normal)

        stack.addArrangedSubview(sym)
        stack.addArrangedSubview(t9Btn)
        stack.addArrangedSubview(space)
        stack.addArrangedSubview(dot)
        stack.addArrangedSubview(send)

        sym.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.14).isActive = true
        t9Btn.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.11).isActive = true
        space.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.39).isActive = true
        dot.widthAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.11).isActive = true
        return stack
    }

    private func makeKey(title: String, fontSize: CGFloat = 17, action: @escaping () -> Void) -> UIButton {
        let btn = ActionButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: fontSize, weight: .regular)
        btn.setTitleColor(Theme.isDark ? .white : .black, for: .normal)
        btn.backgroundColor = Theme.isDark ? UIColor(white: 0.28, alpha: 1) : .white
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

private final class ActionButton: UIButton {
    var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        addTarget(self, action: #selector(didTap), for: .touchUpInside)
    }

    @objc private func didTap() {
        onTap?()
    }
}
