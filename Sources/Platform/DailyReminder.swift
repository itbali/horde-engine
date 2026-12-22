import UIKit
import UserNotifications

/// Напоминание о задании дня (`skin.json` → `dailyReminder`): одно местное уведомление в день и только если задание
/// не пройдено. Система проверить это в момент показа не может, поэтому уведомления ставятся на неделю вперёд по одному
/// и переставляются при запуске, выходе из игры и после выполнения. Неделю не заходил — напоминания кончаются сами
enum DailyReminder {
    static let days = 7
    private static let prefix = "daily_reminder_"
    private static let askedKey = "daily_reminder_asked"
    private static let onKey = "settings_dailyReminder"
    static let defaultText = "Your daily challenge is waiting!"
    private static func localized(_ text: String) -> String { text == defaultText ? L("Your daily challenge is waiting!") : L(text) }

    static var config: PlatformConfig.Reminder? { PlatformConfig.current.dailyReminder }

    /// Включено игроком (окно после первого задания или флажок в настройках)
    static var isOn: Bool { UserDefaults.standard.bool(forKey: onKey) }

    /// Пора показать своё окно: задание хоть раз пройдено, ещё не спрашивали
    static var shouldAsk: Bool {
        guard config != nil else { return false }
        if PlatformConfig.hasArgument("-demoReminder") { return !askedNow }
        return !PlatformConfig.isScripted && !UserDefaults.standard.bool(forKey: askedKey)
            && ProgressionStore.data.dailyClaimed != nil
    }
    private static var askedNow = false

    /// Ответ в своём окне; «да» — дальше системное окно разрешения
    static func answer(_ yes: Bool, done: @escaping (Bool) -> Void = { _ in }) {
        askedNow = true
        UserDefaults.standard.set(true, forKey: askedKey)
        guard yes else { Telemetry.reminderAnswered("not_now"); done(false); return }
        turnOn { granted in
            Telemetry.reminderAnswered(granted ? "allowed" : "denied")
            done(granted)
        }
    }

    static func turnOn(done: @escaping (Bool) -> Void) {
        UserDefaults.standard.set(true, forKey: askedKey)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                UserDefaults.standard.set(granted, forKey: onKey)
                refresh()
                done(granted)
            }
        }
    }

    /// Разрешение отозвали в настройках iOS — флажок игры не должен обещать напоминаний
    static func checkPermission() {
        guard config != nil, isOn else { return }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            guard settings.authorizationStatus == .denied else { return }
            DispatchQueue.main.async { UserDefaults.standard.set(false, forKey: onKey) }
        }
    }

    static func turnOff() {
        UserDefaults.standard.set(false, forKey: onKey)
        refresh()
    }

    struct Planned: Equatable {
        let id: String
        let date: Date
        let text: String
    }

    /// Что поставить: по одному на день в `hour` местного времени, кроме прошедших и дней, чьё задание уже пройдено.
    /// День задания считается на момент показа (`dayKey`: у игры с общей таблицей он меняется в полночь UTC)
    static func plan(now: Date, config: PlatformConfig.Reminder, claimed: String?, calendar: Calendar = .current,
                     dayKey: (Date) -> String) -> [Planned] {
        let texts = config.texts.isEmpty ? [defaultText] : config.texts
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: now),
                  let date = calendar.date(bySettingHour: config.hour, minute: 0, second: 0, of: day),
                  date > now, dayKey(date) != claimed else { return nil }
            let number = Int(calendar.startOfDay(for: date).timeIntervalSince1970 / 86_400)
            return Planned(id: prefix + "\(offset)", date: date, text: texts[number % texts.count])
        }
    }

    /// Переставить уведомления по текущему состоянию
    static func refresh(now: Date = Date()) {
        guard let config, !PlatformConfig.isScripted || PlatformConfig.hasArgument("-demoReminder") else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<days).map { prefix + "\($0)" })
        guard isOn else { return }
        for item in plan(now: now, config: config, claimed: ProgressionStore.data.dailyClaimed, dayKey: { DailyChallenge.dayKey($0) }) {
            let content = UNMutableNotificationContent()
            content.title = ShareCard.gameName
            content.body = localized(item.text)
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: item.date)
            center.add(UNNotificationRequest(identifier: item.id, content: content,
                                             trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
        if PlatformConfig.hasArgument("-demoReminder") {
            center.getPendingNotificationRequests { all in
                for r in all { NSLog("[reminder] %@ %@ %@", r.identifier, "\((r.trigger as? UNCalendarNotificationTrigger)?.dateComponents.description ?? "")", r.content.body) }
            }
        }
    }

    static func isReminder(_ id: String) -> Bool { id.hasPrefix(prefix) }
}
