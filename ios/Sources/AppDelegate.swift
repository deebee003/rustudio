import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = UIColor(red: 25.0 / 255.0,
                                          green: 26.0 / 255.0,
                                          blue: 31.0 / 255.0,
                                          alpha: 1.0)
        window.rootViewController = RustudioViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    // A .rbxl/.rbxlx/.rbxm/.rbxmx opened from the Files app (or "Open in…").
    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        (window?.rootViewController as? RustudioViewController)?.openExternalFile(url)
        return true
    }
}
