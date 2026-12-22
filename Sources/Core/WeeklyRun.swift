import Foundation

extension GameRules {
    /// Забег недели (`rules.json` → `weeklyRun`): раз в неделю — новый, у всех игроков один и тот же. Поля нет — и его нет
    struct WeeklyRun: Decodable, Equatable {
        /// С какой волны начинается (1)
        let startWave: Int?
        /// До какой волны надо хоть раз дойти в обычном забеге, чтобы он открылся (1)
        let unlockWave: Int?
        /// Из каких классов и стволов выбирает неделя; нет — все классы, стволы задания дня (`dailyPool`)
        let classes: [String]?
        let weapons: [String]?
        /// Сколько стволов в руках (2)
        let weaponCount: Int?
        /// Прокачка Арсенала: одинаковая у всех, своя у игрока не действует
        let upgrades: [String: Int]?
        /// Навыки на кнопках, по порядку, и сколько зарядов у каждого
        let skills: [Skill]?
        /// Зарядов у собственных навыков класса недели; нет — их на кнопках нет
        let classSkills: Int?
        /// Можно ли возродиться за видео. Нет — нельзя: в общей таблице все равны
        let revive: Bool?
        /// Монеты за пройденные волны, каждая — раз в неделю
        let rewards: [Reward]?

        struct Skill: Decodable, Equatable { let id: String; let count: Int }
        struct Reward: Decodable, Equatable { let wave: Int; let coins: Int }

        /// Кнопок навыков в бою
        static let maxSkills = 4

        static let shape = PackShape.object([
            "startWave": .any, "unlockWave": .any, "classes": .any, "weapons": .any, "weaponCount": .any, "upgrades": .any,
            "skills": .list(.fields("id", "count")), "classSkills": .any, "revive": .any, "rewards": .list(.fields("wave", "coins")),
        ])

        func validate(isClass: (String) -> Bool, isWeapon: (String) -> Bool, isUpgrade: (String) -> Bool, isSkill: (String) -> Bool) throws {
            func bad(_ why: String) -> ContentError { .badFile("rules", "weeklyRun: " + why) }
            func check(_ ids: [String]?, _ field: String, _ known: (String) -> Bool) throws {
                if ids?.isEmpty == true { throw bad("\(field) — пусто") }
                if let id = ids?.first(where: { !known($0) }) { throw ContentError.unknownID("rules.weeklyRun.\(field)", id) }
            }
            try check(classes, "classes", isClass)
            try check(weapons, "weapons", isWeapon)
            if let id = upgrades?.keys.sorted().first(where: { !isUpgrade($0) }) { throw ContentError.unknownID("rules.weeklyRun.upgrades", id) }
            if let id = skills?.first(where: { !isSkill($0.id) })?.id { throw ContentError.unknownID("rules.weeklyRun.skills", id) }
            if (startWave ?? 1) < 1 || (unlockWave ?? 1) < 1 { throw bad("startWave и unlockWave ≥ 1") }
            if (weaponCount ?? 1) < 1 { throw bad("weaponCount ≥ 1") }
            if (upgrades ?? [:]).values.contains(where: { $0 < 0 }) { throw bad("upgrades ≥ 0") }
            if (skills ?? []).contains(where: { $0.count < 1 }) || (classSkills ?? 1) < 1 { throw bad("зарядов ≥ 1") }
            if (skills ?? []).count > Self.maxSkills || Set((skills ?? []).map(\.id)).count != (skills ?? []).count {
                throw bad("skills — не больше \(Self.maxSkills), без повторов")
            }
            let waves = (rewards ?? []).map(\.wave)
            if waves != Array(Set(waves)).sorted() || (waves.first ?? .max) < (startWave ?? 1) { throw bad("rewards — по возрастанию волн, не раньше startWave") }
            if (rewards ?? []).contains(where: { $0.coins < 1 }) { throw bad("rewards.coins ≥ 1") }
        }
    }
}

/// Забег недели: у всех один герой, одни и те же враги, усиления, события и погода (`RunSeed` от номера недели), а Арсенал,
/// вещи, мастерство, престиж и кошелёк игрока остаются снаружи. Результат — волны и доля начатой — идёт в свою таблицу
/// Game Center. Попыток сколько угодно, считается лучшая. На прогресс не влияет, как и задание дня: дают только монеты
struct WeeklyRun: Equatable {
    /// «2026-W52». Неделя сменяется в понедельник в 00:00 UTC — у всех сразу: таблица общая
    let week: String
    let playerClass: PlayerClass?
    let weapons: [WeaponType]
    let rules: GameRules.WeeklyRun

    /// Из него — всё повторяемое в забеге
    var seed: UInt64 { Self.seed(week) }
    var startWave: Int { rules.startWave ?? 1 }

    private static func seed(_ week: String) -> UInt64 { RunSeed.generatorValue(RunSeed.hash(week), "weekly") }

    /// Недельные задания живут по часам игрока, а этот ключ — всегда по UTC
    static func weekKey(_ date: Date = Date()) -> String { WeeklyTasks.weekKey(date, calendar: calendar) }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Сколько дней до следующего, неполный — за целый
    static func daysLeft(_ date: Date = Date()) -> Int {
        guard let end = calendar.dateInterval(of: .weekOfYear, for: date)?.end else { return 0 }
        return max(1, Int((end.timeIntervalSince(date) / 86_400).rounded(.up)))
    }

    static func forWeek(_ week: String, rules: GameRules.WeeklyRun) -> WeeklyRun {
        var rng = RunSeed.generator(seed(week), "hero")
        let classes = PlayerClass.allCases.filter { rules.classes?.contains($0.rawValue) ?? true }
        let playerClass = classes.isEmpty ? nil : classes[rng.index(classes.count)]
        let pool = rules.weapons?.compactMap(WeaponType.init(rawValue:)) ?? WeaponType.dailyPool
        let weapons = Array(rng.shuffled(pool).prefix(rules.weaponCount ?? 2))
        return WeeklyRun(week: week, playerClass: playerClass, weapons: weapons.isEmpty ? [.starting] : weapons, rules: rules)
    }

    /// Забег этой недели; nil — в игре его нет
    static var current: WeeklyRun? { GameRules.current.weeklyRun.map { forWeek(weekKey(), rules: $0) } }

    static func isUnlocked(_ data: ProgressionData, rules: GameRules.WeeklyRun) -> Bool {
        data.prestige > 0 || data.maxWaveReached >= rules.unlockWave ?? 1
    }

    /// Герой недели — как сохранение, в котором больше ничего нет: по нему и считается всё в бою
    var hero: ProgressionData {
        var data = ProgressionData()
        data.selectedClass = playerClass?.rawValue
        data.classSelected = true
        data.tutorialComplete = true
        data.unlockedWeapons = weapons.map(\.rawValue)
        data.weaponLoadout = data.unlockedWeapons
        data.upgradeLevels = rules.upgrades ?? [:]
        var skills = rules.skills ?? []
        if let count = rules.classSkills, let playerClass {
            let own = ([playerClass.def.startSkill].compactMap { $0 } + ClassSkillUpgrade.skills(for: playerClass).map(\.id))
                .filter { id in !skills.contains { $0.id == id } }
            var seen = Set<String>()
            skills = own.filter { seen.insert($0).inserted }.map { .init(id: $0, count: count) } + skills
        }
        skills = Array(skills.prefix(GameRules.WeeklyRun.maxSkills))
        data.skillLoadout = skills.map(\.id)
        data.activeSkillCounts = Dictionary(skills.map { ($0.id, $0.count) }, uniquingKeysWith: +)
        return data
    }

    // MARK: Результат

    static let pointsPerWave = 1000

    /// Очки: пройденная волна — 1000, начатая — доля перебитых врагов, до 999. Убийства сверх волны (призванные, расколовшиеся)
    /// ничего не добавляют — накрутить на них нельзя
    static func points(startWave: Int, wave: Int, isCleared: Bool, killed: Int, total: Int) -> Int {
        let part = isCleared ? pointsPerWave : min(pointsPerWave - 1, max(0, killed) * pointsPerWave / max(1, total))
        return max(0, wave - startWave) * pointsPerWave + part
    }

    /// Прошёл волну: награды за неё и за прежние, которых на этой неделе ещё не было. Сами монеты — в кошелёк, а не в забег:
    /// иначе у первой попытки было бы на что тратить, а у второй нет
    func claimRewards(clearedWave: Int, data: inout ProgressionData) -> Int {
        var state = WeeklyRunState.current(data, week: week)
        let earned = (rules.rewards ?? []).filter { $0.wave <= clearedWave && !state.claimed.contains($0.wave) }
        guard !earned.isEmpty else { return 0 }
        state.claimed += earned.map(\.wave)
        data.weeklyRun = state
        let coins = earned.reduce(0) { $0 + $1.coins }
        data.coins += coins
        return coins
    }

    /// Запомнить результат; true — лучший за неделю
    @discardableResult
    func record(points: Int, data: inout ProgressionData) -> Bool {
        var state = WeeklyRunState.current(data, week: week)
        let isBest = points > state.best ?? 0
        state.best = max(points, state.best ?? 0)
        data.weeklyRun = state
        return isBest
    }
}

/// Что в сохранении о забеге недели
struct WeeklyRunState: Codable, Equatable {
    var week: String
    /// Лучший результат недели; nil — ещё не играл
    var best: Int?
    /// Волны, за которые награда уже получена
    var claimed: [Int] = []

    /// Состояние этой недели; прошлая неделя не считается
    static func current(_ data: ProgressionData, week: String = WeeklyRun.weekKey()) -> WeeklyRunState {
        if let state = data.weeklyRun, state.week == week { return state }
        return WeeklyRunState(week: week)
    }
}
