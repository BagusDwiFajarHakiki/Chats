import UIKit
import MatrixSDK

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Aktifkan E2EE secara otomatis saat MXSession dimulai
        let sdkOptions = MXSDKOptions.sharedInstance()
        sdkOptions.enableCryptoWhenStartingMXSession = true
        sdkOptions.enableKeyBackupWhenStartingMXCrypto = true
        sdkOptions.disableIdenticonUseForUserAvatar = true

        configureGlobalAppearance()

        let window = UIWindow(frame: UIScreen.main.bounds)
        self.window = window

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLogoutNotification),
            name: .matrixDidLogout,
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
        setRootViewController(nav, animated: animated)
    }

    func showChatList(animated: Bool = true) {
        let chatListVC = ChatListViewController()
        let nav = UINavigationController(rootViewController: chatListVC)
        setRootViewController(nav, animated: animated)
    }

    private func setRootViewController(_ vc: UIViewController, animated: Bool) {
        guard let window = window else { return }
        if animated {
            UIView.transition(with: window, duration: 0.25, options: .transitionCrossDissolve, animations: {
                window.rootViewController = vc
            })
        } else {
            window.rootViewController = vc
        }
    }

    @objc private func handleLogoutNotification() {
        showLogin(animated: true)
    }

    private func configureGlobalAppearance() {
        let navBar = UINavigationBar.appearance()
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
