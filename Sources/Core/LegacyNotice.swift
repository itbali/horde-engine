import Foundation

/// Окно для старых игроков (2.1, просьба владельца): «баланс игры изменился, рекомендуем начать заново» —
/// «Сбросить прогресс» или «Продолжить». Старый игрок — на устройстве есть сохранение прошлых версий
/// (2.0.1 писала те же ключи `zs_ios_progression`, `zs_ios_inventory`), а отметки 2.1 ещё нет.
/// Решается при запуске, до первой записи: свежая установка своё сохранение создаст сама и окна не увидит.
/// Пока игрок не выбрал, окно показывается при каждом запуске. Перед этим — копия старого сохранения
/// в запасные ключи (`backupPrefix`): настоящих сохранений 2.0.1 у нас нет, их разбор — по строкам бинарника.
/// Это переезд игроков первой игры на движке: проверка при запуске — только если игра включила её в `skin.json`
/// (`legacyNotice.enabled`, `Skin.legacyNotice`)
enum LegacyNotice {
    static let seenKey = "zs_v21_notice_done"
    static let backupPrefix = "zs_backup_pre21_"

    /// Показать окно в меню
    private(set) static var pending = false

    static let progressionKey = "zs_ios_progression"
    static let inventoryKey = "zs_ios_inventory"
    static let slotKey = "zs_ios_current_slot"

    /// При запуске, до первого обращения к хранилищам
    static func checkAtLaunch(_ defaults: UserDefaults = .standard) {
        pending = false
        guard defaults.object(forKey: seenKey) == nil else { return }
        let found = savedKeys(progressionKey, defaults) + savedKeys(inventoryKey, defaults)
        guard !found.isEmpty else {
            defaults.set(true, forKey: seenKey)
            return
        }
        for key in found + [slotKey] {
            if let value = defaults.object(forKey: key), defaults.object(forKey: backupPrefix + key) == nil {
                defaults.set(value, forKey: backupPrefix + key)
            }
        }
        migrate(defaults)
        pending = true
    }

    /// Сохранения прошлых версий: ключ как есть или с номером слота (2.0.1 хранила `currentSlot`, а как слот входит
    /// в ключ — по бинарнику не видно: короткие строки Swift в нём не остаются). Свои запасные копии — не в счёт
    static func savedKeys(_ prefix: String, _ defaults: UserDefaults) -> [String] {
        defaults.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefix) && !$0.contains("backup") && !$0.contains("unreadable") }
            .sorted()
    }

    /// Ключ текущего слота: с его номером в конце, иначе без суффикса, иначе первый
    static func currentKey(_ prefix: String, _ defaults: UserDefaults) -> String? {
        let keys = savedKeys(prefix, defaults)
        if defaults.object(forKey: slotKey) != nil {
            let slot = String(defaults.integer(forKey: slotKey))
            if let match = keys.first(where: { $0 != prefix && $0.hasSuffix(slot)
                && !($0.dropLast(slot.count).last?.isNumber ?? true) }) { return match }
        }
        return keys.contains(prefix) ? prefix : keys.first
    }

    /// Перенести сохранение прошлой версии в ключи и формат 2.1, пока хранилища его не перезаписали.
    /// Прогресс 2.0.1 — по разбору бинарника словарь в UserDefaults (а не JSON): переводится в JSON и читается
    /// тем же терпимым разбором поле за полем (`ProgressionData.init(from:)` — имена полей те же, из бинарника).
    /// Рюкзак — JSON (Codable); нечитаемые вещи выпадут по одной (`InventoryData.init(from:)`)
    static func migrate(_ defaults: UserDefaults) {
        if let key = currentKey(progressionKey, defaults), let value = defaults.object(forKey: key),
           let data = progressionJSON(value),
           let decoded = try? JSONDecoder().decode(ProgressionData.self, from: data),
           let encoded = try? JSONEncoder().encode(decoded) {
            defaults.set(encoded, forKey: progressionKey)
        }
        if let key = currentKey(inventoryKey, defaults), key != inventoryKey, let data = defaults.data(forKey: key) {
            defaults.set(data, forKey: inventoryKey)
        }
    }

    /// JSON прогресса из того, что лежит под ключом: уже JSON или словарь (значения, которых нет в JSON, — прочь)
    private static func progressionJSON(_ value: Any) -> Data? {
        if let data = value as? Data { return data }
        guard let dict = value as? [String: Any] else { return nil }
        let clean = dict.filter { JSONSerialization.isValidJSONObject(["v": $0.value]) }
        return try? JSONSerialization.data(withJSONObject: clean)
    }

    /// Выбор игрока: `reset` — как NEW GAME (прогресс, рюкзак, история и рекорды с нуля; настройки остаются)
    static func resolve(reset: Bool, _ defaults: UserDefaults = .standard) {
        if reset {
            CloudSave.shared?.willStartOver()
            ProgressionStore.resetAll()
            InventoryStore.reset()
            RunHistory.reset()
        }
        defaults.set(true, forKey: seenKey)
        pending = false
    }

    #if DEBUG
    /// Тесты и отладочные запуски с `-demo…` окна не видят (иначе оно перекрыло бы меню в UI-тестах);
    /// `-demoLegacyNotice` — показать его (сохранение при этом не трогается до выбора)
    static func debugOverride(arguments: [String]) {
        // Без звука и с языком — запуск как у игрока (проверка настоящего пути окна в симуляторе)
        let quiet: Set<String> = ["-demoMute", "-demoLang"]
        if arguments.contains("-demoLegacyNotice") {
            pending = true
        } else if arguments.contains(where: { $0.hasPrefix("-demo") && !quiet.contains($0) }) {
            pending = false
        }
    }
    #endif
}
