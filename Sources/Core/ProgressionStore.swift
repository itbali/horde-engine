import Foundation

/// Прогресс игрока 2.0.1 — то, что живёт между забегами. В 2.0.1 это
/// `ProgressionManager` с ключом `zs_ios_progression` (поля из strings бинарника:
/// upgradeLevels, activeSkillCounts, weaponLoadout, skillLoadout, selectedClass,
/// classSelected, tutorialComplete). Хранится JSON-ом в UserDefaults.
struct ProgressionData: Codable {
    var coins = 0
    /// Самая дальняя начатая волна — с неё стартует QUICK PLAY, до неё листается выбор в Armory
    var maxWaveReached = 1
    var lastSelectedWave = 1
    var totalKills = 0
    /// id апгрейда (UpgradeDef.id) → уровень
    var upgradeLevels: [String: Int] = [:]
    /// id навыка (SkillDef.id) → сколько есть («Owned: N»)
    /// Стартовые — из пакета (`rules.json` → `progression.skills`)
    var activeSkillCounts: [String: Int] = GameRules.current.progression.skills
    var unlockedWeapons: [String] = [WeaponType.starting.rawValue]
    var weaponLoadout: [String] = [WeaponType.starting.rawValue]
    /// Навыки на кнопках боя (до 3 кнопок в HUD 2.0.1); стартовые — `progression.skillLoadout` пакета
    var skillLoadout: [String] = GameRules.current.progression.skillLoadout
    /// nil — базовый герой; класс выбирается после первого босса и навсегда
    var selectedClass: String?
    var classSelected = false
    var defeatedBosses: [String] = []
    var tutorialComplete = false
    /// День последней награды ежедневного испытания («yyyy-MM-dd», `DailyChallenge`)
    var dailyClaimed: String?
    /// Дней подряд с наградой испытания (`DailyStreak`)
    var dailyStreak = 0
    /// Убийства каждым стволом и каждым классом — мастерство (`WeaponMastery`, `ClassMastery`)
    var weaponKills: [String: Int] = [:]
    var classKills: [String: Int] = [:]
    /// Найденные вещи (id шаблонов) и сеты, за которые уже выдана награда (`Collection`)
    var foundItems: [String] = []
    var claimedSets: [String] = []
    /// Уровень престижа (`Prestige`)
    var prestige = 0
    /// Недельные задания: неделя, прогресс, забранные награды (`WeeklyTasks`)
    var weekly = WeeklyState()
    /// Бестиарий (`Bestiary`): убийства по видам («walker», «boss_brute») и знакомые виды,
    /// которые не забываются при престиже
    var enemyKills: [String: Int] = [:]
    var bestiarySeen: [String] = []
    /// Развитие класса (`ClassSkillUpgrade`, `ClassSpecs`): уровни классовых навыков (id навыка → 0…5)
    /// и выбранные специализации («soldier_30» → «marksman»). Престиж их не трогает
    var skillLevels: [String: Int] = [:]
    var specChoices: [String: String] = [:]
    /// Спутники (`Companions`): кто ходит с героем и купленные (id → убийства вместе с ним). Престиж их не трогает
    var companion: String?
    var companions: [String: Int] = [:]
    /// Забег недели (`WeeklyRun`): лучший результат и полученные награды. Престиж его не трогает
    var weeklyRun: WeeklyRunState?

    /// Ключи JSON сохранения — как у полей, кроме `enemyKills`: в сохранении у него прежнее имя первой игры на движке
    /// (сохранения игроков не меняются; исключение из проверки имён — `EngineNamesTests`)
    enum CodingKeys: String, CodingKey {
        case coins, maxWaveReached, lastSelectedWave, totalKills, upgradeLevels, activeSkillCounts, unlockedWeapons
        case weaponLoadout, skillLoadout, selectedClass, classSelected, defeatedBosses, tutorialComplete, dailyClaimed
        case dailyStreak, weaponKills, classKills, foundItems, claimedSets, prestige, weekly
        case enemyKills = "zombieKills"
        case bestiarySeen, skillLevels, specChoices, companion, companions, weeklyRun
    }

    // Не ломать старые сохранения при добавлении полей: всё опционально при декоде
    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProgressionData()
        coins = (try? c.decode(Int.self, forKey: .coins)) ?? d.coins
        maxWaveReached = (try? c.decode(Int.self, forKey: .maxWaveReached)) ?? d.maxWaveReached
        lastSelectedWave = (try? c.decode(Int.self, forKey: .lastSelectedWave)) ?? d.lastSelectedWave
        totalKills = (try? c.decode(Int.self, forKey: .totalKills)) ?? d.totalKills
        upgradeLevels = (try? c.decode([String: Int].self, forKey: .upgradeLevels)) ?? d.upgradeLevels
        activeSkillCounts = (try? c.decode([String: Int].self, forKey: .activeSkillCounts)) ?? d.activeSkillCounts
        unlockedWeapons = (try? c.decode([String].self, forKey: .unlockedWeapons)) ?? d.unlockedWeapons
        weaponLoadout = (try? c.decode([String].self, forKey: .weaponLoadout)) ?? d.weaponLoadout
        skillLoadout = (try? c.decode([String].self, forKey: .skillLoadout)) ?? d.skillLoadout
        selectedClass = try? c.decode(String.self, forKey: .selectedClass)
        classSelected = (try? c.decode(Bool.self, forKey: .classSelected)) ?? d.classSelected
        defeatedBosses = (try? c.decode([String].self, forKey: .defeatedBosses)) ?? d.defeatedBosses
        tutorialComplete = (try? c.decode(Bool.self, forKey: .tutorialComplete)) ?? d.tutorialComplete
        dailyClaimed = try? c.decode(String.self, forKey: .dailyClaimed)
        dailyStreak = (try? c.decode(Int.self, forKey: .dailyStreak)) ?? d.dailyStreak
        weaponKills = (try? c.decode([String: Int].self, forKey: .weaponKills)) ?? d.weaponKills
        classKills = (try? c.decode([String: Int].self, forKey: .classKills)) ?? d.classKills
        foundItems = (try? c.decode([String].self, forKey: .foundItems)) ?? d.foundItems
        claimedSets = (try? c.decode([String].self, forKey: .claimedSets)) ?? d.claimedSets
        prestige = (try? c.decode(Int.self, forKey: .prestige)) ?? d.prestige
        weekly = (try? c.decode(WeeklyState.self, forKey: .weekly)) ?? d.weekly
        enemyKills = (try? c.decode([String: Int].self, forKey: .enemyKills)) ?? d.enemyKills
        skillLevels = (try? c.decode([String: Int].self, forKey: .skillLevels)) ?? d.skillLevels
        specChoices = (try? c.decode([String: String].self, forKey: .specChoices)) ?? d.specChoices
        companion = try? c.decode(String.self, forKey: .companion)
        companions = (try? c.decode([String: Int].self, forKey: .companions)) ?? d.companions
        weeklyRun = try? c.decode(WeeklyRunState.self, forKey: .weeklyRun)
        // Сохранение до бестиария: знакомы все, чьи волны уже пройдены, и побеждённые боссы
        // Престиж (сброс волн) возможен только после 100-й — значит, знакомы все
        bestiarySeen = (try? c.decode([String].self, forKey: .bestiarySeen))
            ?? Bestiary.reached(maxWave: prestige > 0 ? max(maxWaveReached, Prestige.requiredWave) : maxWaveReached,
                                defeatedBosses: defeatedBosses)
    }
}

enum ProgressionStore {
    private static let key = "zs_ios_progression"

    static var data: ProgressionData = load() {
        didSet { scheduleSave() }
    }

    private static func load() -> ProgressionData {
        // Сохранение настоящей 2.0.1 (если игра встанет обновлением поверх неё) имеет
        // неизвестный формат — до первой перезаписи откладываем его копию
        if let raw = UserDefaults.standard.object(forKey: key),
           UserDefaults.standard.object(forKey: key + "_original_backup") == nil {
            UserDefaults.standard.set(raw, forKey: key + "_original_backup")
        }
        guard let raw = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(ProgressionData.self, from: raw)
        else {
            var fresh = ProgressionData()
            // Перенос монет из прежнего MetaStore, чтобы обновление ничего не отняло
            fresh.coins = UserDefaults.standard.integer(forKey: "meta.coins")
            return fresh
        }
        return decoded
    }

    private static var savePending = false

    /// Сохраняем не на каждую монету, а пачкой в конце кадра
    private static func scheduleSave() {
        guard !savePending else { return }
        savePending = true
        DispatchQueue.main.async {
            savePending = false
            saveNow()
        }
    }

    /// DEBUG `-demoNoSave`: опыты на телефоне автора не трогают его сохранение; полигон (`Sandbox`) —
    /// тоже ничего не пишет, пока он идёт
    static var savingDisabled: Bool {
        #if DEBUG
        return demoNoSave || Sandbox.isActive
        #else
        return false
        #endif
    }

    #if DEBUG
    private static let demoNoSave = ProcessInfo.processInfo.arguments.contains("-demoNoSave")
    #endif

    static func saveNow() {
        guard !savingDisabled else { return }
        if let raw = try? JSONEncoder().encode(data) {
            UserDefaults.standard.set(raw, forKey: key)
        }
    }

    /// NEW GAME: «All progress will be reset»
    static func resetAll() {
        data = ProgressionData()
        saveNow()
        RunSaveStore.clear()
    }

    // MARK: Удобные обёртки

    static var playerClass: PlayerClass? {
        data.selectedClass.flatMap(PlayerClass.init(rawValue:))
    }

    static func upgradeLevel(_ id: String) -> Int { data.upgradeLevels[id] ?? 0 }

    static func skillCount(_ id: String) -> Int { data.activeSkillCounts[id] ?? 0 }

    /// Расход навыка в бою; false — нечего тратить
    @discardableResult
    static func consumeSkill(_ id: String) -> Bool {
        let count = skillCount(id)
        guard count > 0 else { return false }
        data.activeSkillCounts[id] = count - 1
        return true
    }

    /// Начата волна — обновить рекорд (в 2.0.1 «достигнута» = «начата»)
    static func reachWave(_ wave: Int) {
        if wave > data.maxWaveReached { data.maxWaveReached = wave }
    }
}
