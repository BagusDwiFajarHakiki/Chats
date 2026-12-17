import UIKit

final class LoginViewController: UIViewController {

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private let card = UIView()

    private let logoBadgeView = ChatsLogoView()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "Chats"
        l.font = UIFont.systemFont(ofSize: 28, weight: .bold)
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.text = "Akses WhatsApp lewat Beeper Cloud"
        l.font = UIFont.systemFont(ofSize: 13.5)
        l.textAlignment = .center
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let userLabel = LoginViewController.makeSectionLabel("AKUN BEEPER / EMAIL")
    private let passLabel = LoginViewController.makeSectionLabel("PASSWORD")
    private let serverLabel = LoginViewController.makeSectionLabel("HOMESERVER MATRIX")

    private let usernameField = LoginViewController.makeField(
        placeholder: "Username, @user:beeper.com, atau Email",
        text: "",
        isSecure: false
    )

    private let passwordField = LoginViewController.makeField(
        placeholder: "Password Matrix Beeper",
        text: "",
        isSecure: true
    )

    private let homeServerField = LoginViewController.makeField(
        placeholder: "https://matrix.beeper.com",
        text: "https://matrix.beeper.com",
        isSecure: false
    )

    private let serverContainer = UIStackView()
    private let toggleServerButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Server: matrix.beeper.com (Ubah)", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        b.setTitleColor(Theme.waTealGreen, for: .normal)
        b.contentHorizontalAlignment = .left
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let showPasswordButton: UIButton = {
        let b = UIButton(type: .system)
        b.frame = CGRect(x: 0, y: 0, width: 42, height: 34)
        return b
    }()

    private let loginButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Masuk", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = Theme.waTealGreen
        b.layer.cornerRadius = 12
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let spinner: UIActivityIndicatorView = {
        let s = UIActivityIndicatorView(style: .white)
        s.hidesWhenStopped = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private var isServerExpanded = false

    override func viewDidLoad() {
        super.viewDidLoad()
        setupLayout()
        configureInputs()
        setupObservers()
        applyTheme()
        animateEntrance()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyTheme()
    }

    private func animateEntrance() {
        logoBadgeView.alpha = 0
        logoBadgeView.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        card.alpha = 0
        card.transform = CGAffineTransform(translationX: 0, y: 18)

        UIView.animate(
            withDuration: 0.45,
            delay: 0.05,
            usingSpringWithDamping: 0.85,
            initialSpringVelocity: 0.3,
            options: [.curveEaseOut],
            animations: {
                self.logoBadgeView.alpha = 1
                self.logoBadgeView.transform = .identity
                self.card.alpha = 1
                self.card.transform = .identity
            }
        )
    }

    private func configureInputs() {
        loginButton.addTarget(self, action: #selector(handleLogin), for: .touchUpInside)
        toggleServerButton.addTarget(self, action: #selector(toggleServerField), for: .touchUpInside)
        showPasswordButton.addTarget(self, action: #selector(togglePasswordVisibility), for: .touchUpInside)

        homeServerField.keyboardType = .URL
        homeServerField.autocapitalizationType = .none
        homeServerField.autocorrectionType = .no
        homeServerField.spellCheckingType = .no
        homeServerField.inputAssistantItem.leadingBarButtonGroups = []
        homeServerField.inputAssistantItem.trailingBarButtonGroups = []
        homeServerField.returnKeyType = .done
        homeServerField.delegate = self

        usernameField.keyboardType = .emailAddress
        usernameField.autocapitalizationType = .none
        usernameField.autocorrectionType = .no
        usernameField.spellCheckingType = .no
        usernameField.inputAssistantItem.leadingBarButtonGroups = []
        usernameField.inputAssistantItem.trailingBarButtonGroups = []
        usernameField.returnKeyType = .next
        usernameField.delegate = self

        passwordField.autocorrectionType = .no
        passwordField.spellCheckingType = .no
        passwordField.inputAssistantItem.leadingBarButtonGroups = []
        passwordField.inputAssistantItem.trailingBarButtonGroups = []
        passwordField.returnKeyType = .go
        passwordField.delegate = self

        let rightWrapper = UIView(frame: CGRect(x: 0, y: 0, width: 46, height: 34))
        rightWrapper.addSubview(showPasswordButton)
        passwordField.rightView = rightWrapper
        passwordField.rightViewMode = .always

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        tap.cancelsTouchesInView = false
        view.addGestureRecognizer(tap)
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)

        logoBadgeView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(logoBadgeView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)

        card.layer.cornerRadius = 16
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.08
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.layer.shadowRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        serverContainer.axis = .vertical
        serverContainer.spacing = 6
        serverContainer.addArrangedSubview(serverLabel)
        serverContainer.addArrangedSubview(homeServerField)
        serverContainer.isHidden = true

        let stack = UIStackView(arrangedSubviews: [
            userLabel, usernameField,
            passLabel, passwordField,
            toggleServerButton,
            serverContainer,
            loginButton
        ])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(14, after: usernameField)
        stack.setCustomSpacing(12, after: passwordField)
        stack.setCustomSpacing(14, after: serverContainer)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        loginButton.addSubview(spinner)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            logoBadgeView.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor, constant: 34),
            logoBadgeView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            logoBadgeView.widthAnchor.constraint(equalToConstant: 66),
            logoBadgeView.heightAnchor.constraint(equalToConstant: 66),

            titleLabel.topAnchor.constraint(equalTo: logoBadgeView.bottomAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            card.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 22),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -28),

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),

            usernameField.heightAnchor.constraint(equalToConstant: 44),
            passwordField.heightAnchor.constraint(equalToConstant: 44),
            homeServerField.heightAnchor.constraint(equalToConstant: 44),
            loginButton.heightAnchor.constraint(equalToConstant: 48),

            spinner.centerYAnchor.constraint(equalTo: loginButton.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: loginButton.trailingAnchor, constant: -16)
        ])
    }

    private static func makeSectionLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        return l
    }

    private static func makeField(placeholder: String, text: String, isSecure: Bool) -> UITextField {
        let tf = UITextField()
        tf.placeholder = placeholder
        tf.text = text
        tf.isSecureTextEntry = isSecure
        tf.font = UIFont.systemFont(ofSize: 15)
        tf.layer.cornerRadius = 10
        tf.layer.borderWidth = 1
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        tf.leftViewMode = .always
        tf.clearButtonMode = .whileEditing
        tf.translatesAutoresizingMaskIntoConstraints = false
        return tf
    }

    private func setupObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        nc.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
    }

    @objc private func applyTheme() {
        view.backgroundColor = Theme.groupedBackground
        card.backgroundColor = Theme.cardBackground
        titleLabel.textColor = Theme.primaryText
        subtitleLabel.textColor = Theme.secondaryText

        for label in [userLabel, passLabel, serverLabel] {
            label.textColor = Theme.secondaryText
        }

        for field in [usernameField, passwordField, homeServerField] {
            field.backgroundColor = Theme.inputBackground
            field.textColor = Theme.primaryText
            field.layer.borderColor = Theme.separatorColor.cgColor
            field.keyboardAppearance = Theme.isDark ? .dark : .default
        }

        updateEyeIcon()
    }

    private func updateEyeIcon() {
        let isHidden = passwordField.isSecureTextEntry
        let icon = IconFactory.eye(visible: !isHidden, size: 20, color: Theme.secondaryText)
        showPasswordButton.setImage(icon, for: .normal)
        showPasswordButton.tintColor = Theme.secondaryText
    }

    @objc private func handleKeyboard(_ note: Notification) {
        guard let info = note.userInfo,
              let frame = (info[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue else {
            return
        }
        let isShowing = note.name == UIResponder.keyboardWillShowNotification
        let bottomInset = isShowing ? frame.height + 12 : 0
        scrollView.contentInset.bottom = bottomInset
        scrollView.scrollIndicatorInsets.bottom = bottomInset
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func toggleServerField() {
        isServerExpanded.toggle()
        UIView.animate(withDuration: 0.22) {
            self.serverContainer.isHidden = !self.isServerExpanded
            self.view.layoutIfNeeded()
        }
        toggleServerButton.setTitle(
            isServerExpanded ? "Sembunyikan server" : "Server: matrix.beeper.com (Ubah)",
            for: .normal
        )
    }

    @objc private func togglePasswordVisibility() {
        passwordField.isSecureTextEntry.toggle()
        updateEyeIcon()
    }

    @objc private func handleLogin() {
        dismissKeyboard()
        let hs = homeServerField.text ?? ""
        let user = (usernameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = passwordField.text ?? ""

        guard !user.isEmpty, !pass.isEmpty else {
            showAlert(title: "Data Kurang", message: "Isi username/email dan password terlebih dahulu.")
            return
        }

        setLoading(true)
        MatrixService.shared.login(homeServerString: hs, username: user, password: pass) { [weak self] result in
            guard let self = self else { return }
            self.setLoading(false)
            switch result {
            case .success:
                UIView.animate(withDuration: 0.18, animations: {
                    self.card.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
                    self.view.alpha = 0.85
                }) { _ in
                    if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
                        appDelegate.showChatList(animated: true)
                    }
                }
            case .failure(let error):
                self.showAlert(title: "Gagal Masuk", message: error.localizedDescription)
            }
        }
    }

    private func setLoading(_ loading: Bool) {
        loginButton.isEnabled = !loading
        loginButton.alpha = loading ? 0.8 : 1.0
        loginButton.setTitle(loading ? "Memproses..." : "Masuk", for: .normal)
        if loading {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

extension LoginViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if textField == usernameField {
            passwordField.becomeFirstResponder()
        } else if textField == passwordField {
            handleLogin()
        } else {
            textField.resignFirstResponder()
        }
        return true
    }
}

// MARK: - Logo Ikon Aplikasi di Layar Login

private final class ChatsLogoView: UIView {

    private let gradientLayer = CAGradientLayer()
    private let bubbleLayer = CAShapeLayer()
    private let dotsLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 15
        layer.masksToBounds = true

        gradientLayer.colors = [
            Theme.waAccentGreen.cgColor,
            Theme.waTealGreen.cgColor
        ]
        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        layer.addSublayer(gradientLayer)

        bubbleLayer.fillColor = UIColor.white.cgColor
        layer.addSublayer(bubbleLayer)

        dotsLayer.fillColor = Theme.waTealGreen.cgColor
        layer.addSublayer(dotsLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradientLayer.frame = bounds

        let w = bounds.width
        let h = bounds.height
        let bubbleRect = CGRect(x: w * 0.19, y: h * 0.22, width: w * 0.62, height: h * 0.48)
        let path = UIBezierPath(roundedRect: bubbleRect, cornerRadius: w * 0.15)
        path.move(to: CGPoint(x: w * 0.28, y: h * 0.66))
        path.addLine(to: CGPoint(x: w * 0.20, y: h * 0.79))
        path.addLine(to: CGPoint(x: w * 0.39, y: h * 0.70))
        path.close()
        bubbleLayer.path = path.cgPath

        let dotPath = UIBezierPath()
        let r = w * 0.037
        let cy = h * 0.46
        for cxRatio in [0.36, 0.50, 0.64] as [CGFloat] {
            let dotRect = CGRect(x: w * cxRatio - r, y: cy - r, width: r * 2, height: r * 2)
            dotPath.append(UIBezierPath(ovalIn: dotRect))
        }
        dotsLayer.path = dotPath.cgPath
    }
}
