import UIKit

/// Single persistent shell container (ala iPod / BlackBerry Classic):
/// - Top: FIXED CustomStatusBarView (never slides on page transition)
/// - Middle: UINavigationController ("LCD" area that pushes/pops smoothly)
/// - Bezel gap: 6pt separator so keyboard looks physically separate
/// - Bottom: ONE shared taller CustomKeyboardView (214pt) fixed across all screens
final class KeyboardShellViewController: UIViewController {
    static weak var shared: KeyboardShellViewController?
    static let keyboardHeight: CGFloat = 214
    static let bezelGapHeight: CGFloat = 6

    let navController: UINavigationController
    let statusBarView = CustomStatusBarView(title: "Chats")
    let keyboardView: CustomKeyboardView
    private let bezelGapView = UIView()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var gapHeightConstraint: NSLayoutConstraint?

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
                iconView.centerYAnchor.constraint(equalTo: view.centerYAnchor, constant: -110),
                iconView.widthAnchor.constraint(equalToConstant: 84),
                iconView.heightAnchor.constraint(equalToConstant: 84)
            ])
        }

        addChild(navController)
        let navView = navController.view!
        navView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(navView)
        navController.didMove(toParent: self)

        bezelGapView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bezelGapView)

        keyboardView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboardView)

        statusBarView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusBarView)

        let show = (Theme.keyboardMode != .system)
        let kbHeight = keyboardView.heightAnchor.constraint(equalToConstant: show ? Self.keyboardHeight : 0)
        keyboardHeightConstraint = kbHeight
        let gapHeight = bezelGapView.heightAnchor.constraint(equalToConstant: show ? Self.bezelGapHeight : 0)
        gapHeightConstraint = gapHeight

        NSLayoutConstraint.activate([
            statusBarView.topAnchor.constraint(equalTo: view.topAnchor),
            statusBarView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBarView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            navView.topAnchor.constraint(equalTo: view.topAnchor),
            navView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            navView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            navView.bottomAnchor.constraint(equalTo: bezelGapView.topAnchor),

            bezelGapView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bezelGapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bezelGapView.bottomAnchor.constraint(equalTo: keyboardView.topAnchor),
            gapHeight,

            keyboardView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyboardView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyboardView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            kbHeight
        ])

        keyboardView.onToggleMode = { newMode in
            Theme.keyboardMode = (newMode == .t9) ? .t9 : .qwerty
        }
        applyShellTheme()
        updateKeyboardVisibility()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        applyShellTheme()
    }

    func setStatusBarTitle(_ title: String) {
        statusBarView.setTitle(title)
    }

    func applyShellTheme() {
        view.backgroundColor = Theme.screenBackground
        bezelGapView.backgroundColor = Theme.isDark ? UIColor(white: 0.04, alpha: 1) : UIColor(red: 185/255, green: 190/255, blue: 198/255, alpha: 1)
        statusBarView.applyTheme()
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
        bezelGapView.isHidden = !show
        keyboardHeightConstraint?.constant = show ? Self.keyboardHeight : 0
        gapHeightConstraint?.constant = show ? Self.bezelGapHeight : 0
        applyShellTheme()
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
