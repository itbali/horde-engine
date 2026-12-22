import UIKit

/// Настройки звука и вибрации (в 2.0.1 — AudioManager: settings_musicVolume,
/// settings_sfxVolume, settings_hapticsEnabled). Прогресс игрока — в ProgressionStore.
enum MetaStore {
    private static let defaults = UserDefaults.standard

    private enum Key {
        static let musicVolume = "settings_musicVolume"
        static let sfxVolume = "settings_sfxVolume"
        static let haptics = "settings_hapticsEnabled"
        static let showFPS = "settings_showFPS"
        static let hitStop = "settings_hitStop"
        static let lowEnd = "settings_lowEndMode"
        // Ключи прежних версий — читаются один раз как значения по умолчанию
        static let legacyMusic = "settings.musicVolume"
        static let legacySfx = "settings.sfxVolume"
        static let legacyHaptics = "settings.haptics"
    }

    /// Счётчик кадров и узлов в углу экрана (наше, в 2.0.1 не было) — для проверки просадок на телефоне
    /// Счётчик кадров и узлов — только отладочная сборка: в магазинной его нет и у тех, кто включал раньше
    static var showFPS: Bool {
        get {
            #if DEBUG
            return defaults.bool(forKey: Key.showFPS)
            #else
            return false
            #endif
        }
        set { defaults.set(newValue, forKey: Key.showFPS) }
    }

    /// Короткая заморозка кадра при убийстве босса, элиты и сильном крите (наше, по умолчанию включено)
    static var hitStop: Bool {
        get { defaults.object(forKey: Key.hitStop) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.hitStop) }
    }

    /// Замедление в ключевые моменты, если оно есть в игре (`rules.json` → `slowMotion`); по умолчанию включено
    static var slowMotion: Bool {
        get { defaults.object(forKey: "settings_slowMotion") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "settings_slowMotion") }
    }

    /// Режим для слабых телефонов: 30 к/с, без тумана, частиц и покадровой «жизни» декора,
    /// меньше пятен крови. Действует со следующего экрана (частота кадров — сразу)
    static var lowEndMode: Bool {
        get { defaults.bool(forKey: Key.lowEnd) }
        set { defaults.set(newValue, forKey: Key.lowEnd) }
    }

    /// Убрать декоративное движение: системная настройка «Уменьшение движения» или режим слабого телефона
    static var reduceEffects: Bool { UIAccessibility.isReduceMotionEnabled || lowEndMode }

    /// Экран боя — вкладка SCREEN настроек (как настройки веб-версии: миникарта, стрелки, цифры урона,
    /// тряска). По умолчанию всё включено, и у старых сохранений тоже (ключа нет — включено).
    /// Читается каждый кадр, поэтому значения держатся в памяти
    enum Display: String, CaseIterable {
        case minimap, enemyArrows, lootArrows, damageNumbers, critNumbers, screenShake

        var title: String {
            switch self {
            case .minimap: return L("MINIMAP")
            case .enemyArrows: return L("ENEMY ARROWS")
            case .lootArrows: return L("LOOT ARROWS")
            case .damageNumbers: return L("DAMAGE NUMBERS")
            case .critNumbers: return L("CRIT NUMBERS")
            case .screenShake: return L("SCREEN SHAKE")
            }
        }

        fileprivate var key: String { "settings_display_" + rawValue }
    }

    private static var displayCache: [Display: Bool] = [:]

    static func isOn(_ option: Display) -> Bool {
        if let cached = displayCache[option] { return cached }
        let value = defaults.object(forKey: option.key) as? Bool ?? true
        displayCache[option] = value
        return value
    }

    static func set(_ option: Display, _ on: Bool) {
        displayCache[option] = on
        defaults.set(on, forKey: option.key)
    }

    // MARK: Удобство — вкладка COMFORT настроек

    /// По умолчанию всё выключено: экран как был. Значения в памяти — их читают метки, надписи и HUD
    enum Comfort: String, CaseIterable {
        /// Знаки рядом с цветом: редкость, добыча, метки ударов, «не хватает монет»
        case colorMarks
        /// Надписи боя, HUD, карточек и окон крупнее (`textScale`)
        case bigText
        /// Кнопки слева, джойстик справа
        case leftHand

        var title: String {
            switch self {
            case .colorMarks: return L("COLOR MARKS")
            case .bigText: return L("BIG TEXT")
            case .leftHand: return L("LEFT HAND")
            }
        }

        var hint: String {
            switch self {
            case .colorMarks: return L("Signs next to colors: rarity, loot, danger")
            case .bigText: return L("Larger numbers, cards and hints")
            case .leftHand: return L("Buttons on the left, joystick on the right")
            }
        }

        fileprivate var key: String { "settings_comfort_" + rawValue }
    }

    private static var comfortCache: [Comfort: Bool] = {
        #if DEBUG
        // `-demoComfort colorMarks,bigText,leftHand` — снимки; сохранённые настройки не трогаем
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demoComfort"), i + 1 < args.count {
            return Dictionary(uniqueKeysWithValues: args[i + 1].split(separator: ",").compactMap { Comfort(rawValue: String($0)) }.map { ($0, true) })
        }
        #endif
        return [:]
    }()
    /// Растёт при каждой смене: HUD открытого боя собирается заново (`GameScene.dismissOverlay`)
    private(set) static var comfortVersion = 0

    static func isOn(_ option: Comfort) -> Bool {
        if let cached = comfortCache[option] { return cached }
        let value = defaults.bool(forKey: option.key)
        comfortCache[option] = value
        return value
    }

    static func set(_ option: Comfort, _ on: Bool) {
        guard isOn(option) != on else { return }
        comfortCache[option] = on
        comfortVersion += 1
        defaults.set(on, forKey: option.key)
    }

    /// Во сколько раз крупнее надписи, у которых есть место расти
    static var textScale: CGFloat { isOn(.bigText) ? 1.2 : 1 }

    // MARK: Автоприцел — вкладка AIM настроек (просьба владельца 18.12.2026: «автоприцел вынести в отдельный блок»)

    /// Кого оружие выбирает целью. По умолчанию — мини-боссы: для прицела они вдвое ближе, чем на деле
    /// (`DamageableTarget.aimWeight`), иначе посреди орды в мини-босса почти не стреляли (замер 18.12.2026)
    enum AimPriority: String, CaseIterable {
        case bosses, nearest, weakest

        var title: String {
            switch self {
            case .bosses: return L("MINI-BOSSES FIRST")
            case .nearest: return L("NEAREST")
            case .weakest: return L("WEAKEST")
            }
        }

        var hint: String {
            switch self {
            case .bosses: return L("A mini-boss counts as twice as close as it is.")
            case .nearest: return L("Always the closest enemy, as in the original game.")
            case .weakest: return L("The enemy with the least health in range: more finishing blows.")
            }
        }
    }

    private static var aimCache: (priority: AimPriority, lock: Bool, marker: Bool)?

    /// Читается каждым выстрелом — значения в памяти
    private static var aim: (priority: AimPriority, lock: Bool, marker: Bool) {
        if let aimCache { return aimCache }
        let value = (defaults.string(forKey: "settings_aimPriority").flatMap(AimPriority.init(rawValue:)) ?? .bosses,
                     defaults.bool(forKey: "settings_aimLock"),
                     defaults.bool(forKey: "settings_aimMarker"))
        aimCache = value
        return value
    }

    static var aimPriority: AimPriority {
        get { aim.priority }
        set { aimCache = nil; defaults.set(newValue.rawValue, forKey: "settings_aimPriority") }
    }

    /// Не менять цель, пока она жива и в радиусе (по умолчанию выключено: цель меняется, если новая заметно ближе)
    static var aimLock: Bool {
        get { aim.lock }
        set { aimCache = nil; defaults.set(newValue, forKey: "settings_aimLock") }
    }

    /// Метка над текущей целью оружия (по умолчанию выключена — экран боя как раньше)
    static var aimMarker: Bool {
        get { aim.marker }
        set { aimCache = nil; defaults.set(newValue, forKey: "settings_aimMarker") }
    }

    static var hapticsEnabled: Bool {
        get { defaults.object(forKey: Key.haptics) as? Bool ?? defaults.object(forKey: Key.legacyHaptics) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.haptics) }
    }

    /// DEBUG `-demoMute`: тесты и замеры без звука (сохранённые настройки не трогаем). Приложение-хост
    /// модульных тестов (его запускает XCTest, без аргументов) — тоже без звука: владелец просит тесты на Mac тихо
    static let isMuted: Bool = {
        #if DEBUG
        let process = ProcessInfo.processInfo
        return process.arguments.contains("-demoMute") || process.environment["XCTestConfigurationFilePath"] != nil
        #else
        return false
        #endif
    }()

    static var musicVolume: Float {
        get { isMuted ? 0 : defaults.object(forKey: Key.musicVolume) as? Float ?? defaults.object(forKey: Key.legacyMusic) as? Float ?? 0.6 }
        set { defaults.set(newValue, forKey: Key.musicVolume) }
    }

    static var sfxVolume: Float {
        get { isMuted ? 0 : defaults.object(forKey: Key.sfxVolume) as? Float ?? defaults.object(forKey: Key.legacySfx) as? Float ?? 0.8 }
        set { defaults.set(newValue, forKey: Key.sfxVolume) }
    }
}
