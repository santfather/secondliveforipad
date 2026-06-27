import UIKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        AppLog.installCrashHandlers()
        AppLog.info("Application launching (device log: \(AppLog.deviceLogPath))", category: .general)

        window = UIWindow(frame: UIScreen.main.bounds)
        window?.backgroundColor = .black
        let root = ViewController()
        window?.rootViewController = root
        window?.makeKeyAndVisible()
        window?.layoutIfNeeded()
        AppLog.info("Window ready, rootViewController set", category: .general)
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        AppLog.info("Application will terminate", category: .general)
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        AppLog.info("Application did enter background", category: .general)
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        AppLog.info("Application did become active", category: .general)
    }
}
