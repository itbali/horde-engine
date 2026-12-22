import UIKit
import UserNotifications

/// Окно создаёт SceneDelegate: iOS 27 останавливает приложения без жизненного цикла UIScene
/// (на iOS 26 было только предупреждение — симуляторы 26.5 не падали, телефон на 27.2 падал при запуске).
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Аналитика — до первой сцены (Firebase просит настраивать при запуске); включает её игра в skin.json
        Telemetry.start()
        CloudSave.start()
        if DailyReminder.config != nil { UNUserNotificationCenter.current().delegate = self }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }
}

/// Напоминание о задании дня: в открытой игре не показывается, открытие из него — в аналитику
extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if DailyReminder.isReminder(response.notification.request.identifier) { Telemetry.reminderOpened() }
        done()
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = GameViewController()
        window.makeKeyAndVisible()
        self.window = window
    }
}
