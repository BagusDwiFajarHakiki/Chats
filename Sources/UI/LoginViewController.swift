import UIKit

final class LoginViewController: UIViewController {

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    private let logoBadgeView = ChatsLogoView()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "Chats"
        l.font = UIFont.systemFont(ofSize: 28, weight: .bold)
        l.textColor = Theme.primaryText
        l.textAlignment = .center
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.text = "Akses WhatsApp lewat Beeper Cloud"
        l.font = UIFont.systemFont(ofSize: 13.5)
        l.textColor = Theme.secondaryText
        l.textAlignment = .center
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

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
        b.setTitle("Lihat", for: .normal)
        b.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        b.setTitleColor(Theme.waTealGreen, for: .normal)
        b.frame = CGRect(x: 0, y: 0, width: 52, height: 34)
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

    private let tipCard: UIView = {
        let v = UIView()
        v.backgroundColor = UIColor(red: 232/255, green: 245/255, blue: 241/255, alpha: 1)
        v.layer.cornerRadius = 12
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let infoLabel: UILabel = {
        let l = UILabel()
        l.text = "Belum punya password Matrix Beeper? Buka app.element.io, pilih server matrix.beeper.com, lalu klik 'Forgot password' untuk membuat password login."
        l.font = UIFont.systemFont(ofSize: 12)
        l.textColor = Theme.waHeaderGreen
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private var isServerExpanded = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 244/255, green: 246/255, blue: 248/255, alpha: 1)
        setupLayout()
        configureInputs()
        setupKeyboardObservers()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func configureInputs() {
        loginButton.addTarget(self, action: #selector(handleLogin), for: .touchUpInside)
        toggleServerButton.addTarget(self, action: #selector(toggleServerField), for: .touchUpInside)
        showPasswordButton.addTarget(self, action: #selector(togglePasswordVisibility), for: .touchUpInside)

        homeServerField.keyboardType = .URL
        homeServerField.autocapitalizationType = .none
        homeServerField.autocorrectionType = .no
        homeServerField.returnKeyType = .done
        homeServerField.delegate = self

        usernameField.keyboardType = .emailAddress
        usernameField.autocapitalizationType = .none
        usernameField.autocorrectionType = .no
        usernameField.returnKeyType = .next
        usernameField.delegate = self

        passwordField.returnKeyType = .go
        passwordField.delegate = self

        let rightWrapper = UIView(frame: CGRect(x: 0, y: 0, width: 58, height: 34))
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

        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 16
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.06
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.layer.shadowRadius = 12
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        let userLabel = makeSectionLabel("AKUN BEEPER / EMAIL")
        let passLabel = makeSectionLabel("PASSWORD")
        let serverLabel = makeSectionLabel("HOMESERVER MATRIX")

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

        contentView.addSubview(tipCard)
        tipCard.addSubview(infoLabel)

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

            logoBadgeView.topAnchor.constraint(equalTo: contentView.safeAreaLayoutGuide.topAnchor, constant: 26),
            logoBadgeView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            logoBadgeView.widthAnchor.constraint(equalToConstant: 64),
            logoBadgeView.heightAnchor.constraint(equalToConstant: 64),

            titleLabel.topAnchor.constraint(equalTo: logoBadgeView.bottomAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            card.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 20),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -20),

            usernameField.heightAnchor.constraint(equalToConstant: 44),
            passwordField.heightAnchor.constraint(equalToConstant: 44),
            homeServerField.heightAnchor.constraint(equalToConstant: 44),
            loginButton.heightAnchor.constraint(equalToConstant: 48),

            spinner.centerYAnchor.constraint(equalTo: loginButton.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: loginButton.trailingAnchor, constant: -16),

            tipCard.topAnchor.constraint(equalTo: card.bottomAnchor, constant: 14),
            tipCard.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            tipCard.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            tipCard.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -24),

            infoLabel.topAnchor.constraint(equalTo: tipCard.topAnchor, constant: 12),
            infoLabel.bottomAnchor.constraint(equalTo: tipCard.bottomAnchor, constant: -12),
            infoLabel.leadingAnchor.constraint(equalTo: tipCard.leadingAnchor, constant: 14),
            infoLabel.trailingAnchor.constraint(equalTo: tipCard.trailingAnchor, constant: -14)
        ])
    }

    private func makeSectionLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        l.textColor = Theme.secondaryText
        return l
    }

    private static func makeField(placeholder: String, text: String, isSecure: Bool) -> UITextField {
        let tf = UITextField()
        tf.placeholder = placeholder
        tf.text = text
        tf.isSecureTextEntry = isSecure
        tf.font = UIFont.systemFont(ofSize: 15)
        tf.textColor = Theme.primaryText
        tf.backgroundColor = UIColor(red: 247/255, green: 249/255, blue: 250/255, alpha: 1)
        tf.layer.cornerRadius = 10
        tf.layer.borderWidth = 1
        tf.layer.borderColor = Theme.separatorColor.cgColor
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        tf.leftViewMode = .always
        tf.clearButtonMode = .whileEditing
        tf.translatesAutoresizingMaskIntoConstraints = false
        return tf
    }

    private func setupKeyboardObservers() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleKeyboard(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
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
        serverContainer.isHidden = !isServerExpanded
        toggleServerButton.setTitle(
            isServerExpanded ? "Sembunyikan server" : "Server: matrix.beeper.com (Ubah)",
            for: .normal
        )
    }

    @objc private func togglePasswordVisibility() {
        passwordField.isSecureTextEntry.toggle()
        let title = passwordField.isSecureTextEntry ? "Lihat" : "Tutup"
        showPasswordButton.setTitle(title, for: .normal)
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
            self?.setLoading(false)
            switch result {
            case .success:
                if let appDelegate = UIApplication.shared.delegate as? AppDelegate {
                    appDelegate.showChatList(animated: true)
                }
            case .failure(let error):
                self?.showAlert(title: "Gagal Masuk", message: error.localizedDescription)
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
