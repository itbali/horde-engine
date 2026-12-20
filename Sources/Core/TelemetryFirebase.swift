#if canImport(FirebaseAnalytics) && canImport(FirebaseCore)
import FirebaseAnalytics
import FirebaseCore
import Foundation

/// Приёмник Firebase Analytics. Собирается, только если игра подключила SDK в `project.yml`
/// (пакет firebase-ios-sdk, продукт FirebaseAnalytics) — у базовой игры его нет, и этого файла как бы нет.
/// Сессии, первый запуск и удержание (D1/D7/D30) Firebase считает сам; от движка — события `Telemetry`.
final class FirebaseTelemetrySink: TelemetrySink {
    /// nil — в бандле нет `GoogleService-Info.plist` (файл из консоли Firebase, кладётся в Resources игры):
    /// без него `FirebaseApp.configure()` роняет приложение
    static func make(bundle: Bundle = .main) -> FirebaseTelemetrySink? {
        guard bundle.path(forResource: "GoogleService-Info", ofType: "plist") != nil else {
            NSLog("Telemetry: нет GoogleService-Info.plist — Firebase выключен")
            return nil
        }
        if FirebaseApp.app() == nil { FirebaseApp.configure() }
        return FirebaseTelemetrySink()
    }

    func log(_ event: TelemetryEvent) {
        // С именем модуля: `Analytics` — слишком общее имя, чтобы полагаться, что в движке такого не будет
        FirebaseAnalytics.Analytics.logEvent(event.name, parameters: event.params.isEmpty ? nil : event.params)
    }

    func setUserProperty(_ value: String?, name: String) {
        FirebaseAnalytics.Analytics.setUserProperty(value, forName: name)
    }
}
#endif
