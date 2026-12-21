import UIKit
import MatrixSDK
import SDWebImage
import SDWebImageWebPCoder

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        SDImageCodersManager.shared.addCoder(SDImageWebPCoder.shared)
        let sdkOptions = MXSDKOptions.sharedInstance()
        sdkOptions.enableCryptoWhenStartingMXSession = true
        sdkOptions.enableKeyBackupWhenStartingMXCrypto = true
        sdkOptions.disableIdenticonUseForUserAvatar = true

        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window

        applyThemeToWindowAndNavBar()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLogoutNotification),
            name: .matrixDidLogout,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThemeDidChange),
            name: .themeDidChange,
            object: nil
        )

        if MatrixService.shared.isLoggedIn {
            MatrixService.shared.restoreSavedSession()
            showChatList(animated: false)
        } else {
            showLogin(animated: false)
        }

        window.makeKeyAndVisible()
        return true
    }

    func showLogin(animated: Bool = true) {
        let loginVC = LoginViewController()
        let nav = UINavigationController(rootViewController: loginVC)
        nav.navigationBar.isHidden = true
        setRootViewController(nav, animated: animated, isForward: false)
    }

    func showChatList(animated: Bool = true) {
        let chatListVC = ChatListViewController()
        let nav = UINavigationController(rootViewController: chatListVC)
        applyNavBarStyle(nav.navigationBar)
        let shell = KeyboardShellViewController(navigationController: nav)
        setRootViewController(shell, animated: animated, isForward: true)
    }

    private func setRootViewController(_ newVC: UIViewController, animated: Bool, isForward: Bool) {
        guard let window = window else { return }
        guard animated, let oldView = window.rootViewController?.view else {
            window.rootViewController = newVC
            return
        }

        let width = window.bounds.width
        let offset = isForward ? width * 0.25 : -width * 0.25

        window.rootViewController = newVC
        newVC.view.frame = window.bounds
        newVC.view.alpha = 0
        newVC.view.transform = CGAffineTransform(translationX: offset, y: 0)

        window.insertSubview(oldView, belowSubview: newVC.view)

        UIView.animate(
            withDuration: 0.36,
            delay: 0,
            usingSpringWithDamping: 0.92,
            initialSpringVelocity: 0.4,
            options: [.curveEaseOut],
            animations: {
                newVC.view.alpha = 1
                newVC.view.transform = .identity
                oldView.alpha = 0
                oldView.transform = CGAffineTransform(translationX: -offset * 0.6, y: 0)
            },
            completion: { _ in
                oldView.transform = .identity
                oldView.alpha = 1
                oldView.removeFromSuperview()
            }
        )
    }

    @objc private func handleLogoutNotification() {
        showLogin(animated: true)
    }

    @objc private func handleThemeDidChange() {
        guard let win = window else {
            applyThemeToWindowAndNavBar()
            return
        }
        UIView.transition(with: win, duration: 0.25, options: [.transitionCrossDissolve], animations: {
            self.applyThemeToWindowAndNavBar()
        })
    }

    private func applyThemeToWindowAndNavBar() {
        if #available(iOS 13.0, *) {
            switch Theme.currentThemeMode {
            case .system: window?.overrideUserInterfaceStyle = .unspecified
            case .light: window?.overrideUserInterfaceStyle = .light
            case .dark: window?.overrideUserInterfaceStyle = .dark
            }
        }

        let navBar = UINavigationBar.appearance()
        applyNavBarStyle(navBar)

        if let shell = window?.rootViewController as? KeyboardShellViewController {
            applyNavBarStyle(shell.navController.navigationBar)
            shell.updateKeyboardVisibility()
        } else if let nav = window?.rootViewController as? UINavigationController {
            applyNavBarStyle(nav.navigationBar)
        }
    }

    private func applyNavBarStyle(_ navBar: UINavigationBar) {
        navBar.barTintColor = Theme.waHeaderGreen
        navBar.tintColor = .white
        navBar.isTranslucent = false
        navBar.barStyle = .black
        navBar.titleTextAttributes = [
            .foregroundColor: UIColor.white,
            .font: UIFont.boldSystemFont(ofSize: 18)
        ]
    }
}
