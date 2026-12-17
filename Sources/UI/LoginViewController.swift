import UIKit

final class LoginViewController: UIViewController {

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    private let headerView: UIView = {
        let v = UIView()
        v.backgroundColor = Theme.waHeaderGreen
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.text = "Chats"
        l.font = UIFont.boldSystemFont(ofSize: 26)
        l.textColor = .white
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.text = "Akses WhatsApp via Beeper Cloud di iOS 12"
        l.font = UIFont.systemFont(ofSize: 13)
        l.textColor = UIColor.white.withAlphaComponent(0.9)
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    private let homeServerField = LoginViewController.makeField(
        placeholder: "https://matrix.beeper.com",
        text: "https://matrix.beeper.com",
        isSecure: false
    )

    private let usernameField = LoginViewController.makeField(
        placeholder: "Username atau @user:beeper.com",
        text: "",
        isSecure: false
    )

    private let passwordField = LoginViewController.makeField(
        placeholder: "Password Matrix Beeper",
        text: "",
        isSecure: true
    )

    private let loginButton: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Masuk", for: .normal)
        b.titleLabel?.font = UIFont.boldSystemFont(ofSize: 16)
        b.setTitleColor(.white, for: .normal)
        b.backgroundColor = Theme.waTealGreen
        b.layer.cornerRadius = 8
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let spinner: UIActivityIndicatorView = {
        let s = UIActivityIndicatorView(style: .white)
        s.hidesWhenStopped = true
        s.translatesAutoresizingMaskIntoConstraints = false
        return s
    }()

    private let infoLabel: UILabel = {
        let l = UILabel()
        l.text = "Tip: Jika belum punya password Matrix untuk akun Beeper, buka app.element.io dengan homeserver matrix.beeper.com lalu klik 'Forgot password' untuk membuat password login."
        l.font = UIFont.systemFont(ofSize: 12)
        l.textColor = Theme.secondaryText
        l.numberOfLines = 0
        l.translatesAutoresizingMaskIntoConstraints = false
        return l
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 245/255, green: 247/255, blue: 248/255, alpha: 1)
        setupLayout()
        setupKeyboardDismiss()

        loginButton.addTarget(self, action: #selector(handleLogin), for: .touchUpInside)
        homeServerField.keyboardType = .URL
        homeServerField.autocapitalizationType = .none
        homeServerField.autocorrectionType = .no
        usernameField.autocapitalizationType = .none
        usernameField.autocorrectionType = .no
    }

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)

        contentView.addSubview(headerView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)

        let card = UIView()
        card.backgroundColor = .white
        card.layer.cornerRadius = 12
        card.layer.borderWidth = 0.5
        card.layer.borderColor = Theme.separatorColor.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        let hsLabel = makeSectionLabel("Homeserver")
        let userLabel = makeSectionLabel("Username / Matrix ID")
        let passLabel = makeSectionLabel("Password")

        let stack = UIStackView(arrangedSubviews: [
            hsLabel, homeServerField,
            userLabel, usernameField,
            passLabel, passwordField,
            loginButton,
            infoLabel
        ])
        stack.axis = .vertical
        stack.spacing = 10
        stack.setCustomSpacing(16, after: passwordField)
        stack.setCustomSpacing(14, after: loginButton)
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

            headerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            headerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            titleLabel.topAnchor.constraint(equalTo: headerView.safeAreaLayoutGuide.topAnchor, constant: 24),
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor, constant: 20),
            titleLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor, constant: -20),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerView.bottomAnchor, constant: -22),

            card.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 16),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -24),

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),

            homeServerField.heightAnchor.constraint(equalToConstant: 42),
            usernameField.heightAnchor.constraint(equalToConstant: 42),
            passwordField.heightAnchor.constraint(equalToConstant: 42),
            loginButton.heightAnchor.constraint(equalToConstant: 46),

            spinner.centerYAnchor.constraint(equalTo: loginButton.centerYAnchor),
            spinner.trailingAnchor.constraint(equalTo: loginButton.trailingAnchor, constant: -16)
        ])
    }

    private func makeSectionLabel(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = UIFont.boldSystemFont(ofSize: 12)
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
        tf.backgroundColor = UIColor(red: 248/255, green: 249/255, blue: 250/255, alpha: 1)
        tf.layer.cornerRadius = 8
        tf.layer.borderWidth = 1
        tf.layer.borderColor = Theme.separatorColor.cgColor
        tf.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        tf.leftViewMode = .always
        tf.translatesAutoresizingMaskIntoConstraints = false
        return tf
    }

    private func setupKeyboardDismiss() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissKeyboard))
        view.addGestureRecognizer(tap)
    }

    @objc private func dismissKeyboard() {
        view.endEditing(true)
    }

    @objc private func handleLogin() {
        dismissKeyboard()
        let hs = homeServerField.text ?? ""
        let user = (usernameField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let pass = passwordField.text ?? ""

        guard !user.isEmpty, !pass.isEmpty else {
            showAlert(title: "Data Kurang", message: "Isi username dan password terlebih dahulu.")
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
        loginButton.alpha = loading ? 0.7 : 1.0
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
