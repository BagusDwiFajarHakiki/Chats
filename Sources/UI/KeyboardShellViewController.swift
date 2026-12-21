import UIKit

/// Single persistent shell container (ala iPod):
/// - Top: UINavigationController ("LCD" area that pushes/pops smoothly)
/// - Bottom: ONE shared CustomKeyboardView that stays completely fixed across all screens
final class KeyboardShellViewController: UIViewController {
    static weak var shared: KeyboardShellViewController?

    let navController: UINavigationController
    let keyboardView: CustomKeyboardView
    private var keyboardHeightConstraint: NSLayoutConstraint?

    override var prefersStatusBarHidden: Bool { return true }

    init(navigationController: UINavigationController) {
        self.navController = navigationController
        let initial: CustomKeyboardView.LayoutMode = (Theme.keyboardMode == .t9) ? .t9 : .qwerty
        self.keyboardView = CustomKeyboardView(initialMode: initial)
        super.init(nibName: nil, bundle: nil)
        KeyboardShellViewController.shared = self
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.screenBackground

        if let icon = Self.loadAppIcon() {
            let iconView = UIImageView(image: icon)
            iconView.contentMode = .scaleAspectFit
            iconView.layer.cornerRadius = 18
            iconView.clipsToBounds = true
            iconView.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(iconView)
            NSLayoutConstraint.activate([
                iconView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                iconView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -93),
                iconView.widthAnchor.constraint(equalToConstant: 84),
                iconView.heightAnchor.constraint(equalToConstant: 84)
            ])
        }

        addChild(navController)
        let navView = navController.view!
        navView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(navView)
        navController.didMove(toParent: self)

        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)

        let kbHeight = keyboardView.heightAnchor.constraint(equalToConstant: Theme.keyboardMode == .system ? 0 : 186)
        keyboardHeightConstraint = kbHeight

        NSLayoutConstraint.activate([
            navView.topAnchor.constraint(equalTo: view.topAnchor),
            navView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navView.bottomAnchor.constraint(equalTo: keyboardView.topAnchor),

            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            kbHeight
        ])

        keyboardView.onToggleMode = { newMode in
            Theme.keyboardMode = (newMode == .t9) ? .t9 : .qwerty
        }
        updateKeyboardVisibility()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        view.backgroundColor = Theme.screenBackground
        keyboardView.applyTheme()
    }

    private static func loadAppIcon() -> UIImage? {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let last = files.last {
            return UIImage(named: last)
        }
        return UIImage(named: "AppIcon")
    }

    func updateKeyboardVisibility() {
        let show = (Theme.keyboardMode != .system)
        keyboardView.isHidden = !show
        keyboardHeightConstraint?.constant = show ? 186 : 0
        keyboardView.applyTheme()
        view.layoutIfNeeded()
    }

    func clearCallbacks() {
        keyboardView.onInsertText = nil
        keyboardView.onDeleteBackward = nil
        keyboardView.onReplaceLastCharacter = nil
        keyboardView.onReturn = nil
        keyboardView.onShortcutBack = nil
        keyboardView.onShortcutSettings = nil
        keyboardView.onShortcutSelect = nil
        keyboardView.onScrollUp = nil
        keyboardView.onScrollDown = nil
    }
}
