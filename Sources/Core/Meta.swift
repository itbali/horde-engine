import Foundation

// Долгий прогресс между забегами: мастерство оружия и класса, престиж, серия дней, недельные задания,
// коллекция вещей и общий расчёт монет. Здесь только чистые функции над данными — их проверяют тесты
// (правило владельца: тесты на логику и деньги). Состояние лежит в `ProgressionData`, числа — в пакете
// (`rules.json`, `GameRules`).

/// Монеты за одно событие: основа × Greed × серия убийств × усиление «Золотая лихорадка» × престиж.
/// Общий множитель не выше `maxMultiplier`, чтобы складывающиеся бонусы не ломали экономику
enum CoinMath {
    static var maxMultiplier: Double { GameRules.current.coins.maxMultiplier }

    static func multiplier(greedLevel: Int, combo: Double = 1, perk: Double = 1, prestige: Int = 0) -> Double {
        let greed = 1 + UpgradeDef.effect("greed", level: greedLevel)
        return min(maxMultiplier, greed * combo * perk * Prestige.coinMultiplier(prestige))
    }

    /// floor(основа × множитель), как Greed в 2.0.1
    static func coins(_ base: Int, greedLevel: Int, combo: Double = 1, perk: Double = 1, prestige: Int = 0) -> Int {
        Int((Double(base) * multiplier(greedLevel: greedLevel, combo: combo, perk: perk, prestige: prestige)).rounded(.down))
    }

    /// Серия убийств подряд (без паузы дольше `Combo.window`): +`step` монет за каждые `every` убийств, прибавка
    /// не больше `max` (`rules.json` → `coins.combo`; зомби-игра: +10% за каждые 10, не больше ×2)
    static func comboMultiplier(_ combo: Int) -> Double {
        let c = GameRules.current.coins.combo
        return 1 + min(c.max, Double(combo / c.every) * c.step)
    }
}

/// Мастерство оружия: уровни за убийства этим стволом (пороги), +доля урона за уровень (`rules.json` → `weaponMastery`)
enum WeaponMastery {
    static var thresholds: [Int] { GameRules.current.weaponMastery.thresholds }
    static var maxLevel: Int { thresholds.count }

    static func level(kills: Int) -> Int { thresholds.filter { kills >= $0 }.count }
    static func damageBonus(level: Int) -> Double { GameRules.current.weaponMastery.damagePerLevel * Double(min(level, maxLevel)) }
    /// Убийств до следующего уровня (nil — максимум)
    static func nextThreshold(kills: Int) -> Int? { thresholds.first { kills < $0 } }

    /// Что даёт и сколько до следующего: «Мастерство 3/10: +6% урона · 420/700 убийств»
    static func summary(kills: Int) -> String {
        let level = level(kills: kills)
        let bonus = Int((damageBonus(level: level) * 100).rounded())
        guard let next = nextThreshold(kills: kills) else { return L("Mastery %d/%d: +%d%% damage (max)", level, maxLevel, bonus) }
        return L("Mastery %d/%d: +%d%% damage · %d/%d kills", level, maxLevel, bonus, kills, next)
    }
}

/// Мастерство класса: уровни за убийства этим классом (`rules.json` → `classMastery`). Каждый уровень +доля урона;
/// с уровней перков — особый навык класса (`ClassMastery.perks`, `perks` в classes.json)
enum ClassMastery {
    static var thresholds: [Int] { GameRules.current.classMastery.thresholds }
    static var maxLevel: Int { thresholds.count }
    /// +доля урона за уровень (`PlayerStatsBuilder`)
    static var damagePerLevel: Double { GameRules.current.classMastery.damagePerLevel }
    /// Уровни, на которых классы пакета получают перки (`perks` в classes.json)
    static var perkLevels: [Int] { Set(GameContent.current.classes.flatMap { $0.perks.map(\.level) }).sorted() }

    static func level(kills: Int) -> Int { thresholds.filter { kills >= $0 }.count }
    static func nextThreshold(kills: Int) -> Int? { thresholds.first { kills < $0 } }
    /// Прибавка урона уровня, в процентах (для подписей)
    static func damageBonusPercent(level: Int) -> Int { Int((Double(min(level, maxLevel)) * damagePerLevel * 100).rounded()) }

    /// Что даёт и сколько до следующего: «+4% урона · до уровня 5: 1210/1600 убийств»
    static func summary(kills: Int) -> String {
        let level = level(kills: kills)
        guard let next = nextThreshold(kills: kills) else { return L("+%d%% damage (max level)", damageBonusPercent(level: level)) }
        return L("+%d%% damage · to level %d: %d/%d kills", damageBonusPercent(level: level), level + 1, kills, next)
    }

    struct Perk {
        let level: Int
        let title: String
        let details: String
    }

    /// Перки мастерства класса — из пакета (`content/classes.json`, `perks`)
    static func perks(_ playerClass: PlayerClass) -> [Perk] {
        playerClass.def.perks.map { Perk(level: $0.level, title: L($0.title), details: L($0.details)) }
    }
}

/// Престиж: с волны `requiredWave` можно начать волны заново ради постоянного бонуса урона и монет за уровень
/// (`rules.json` → `prestige`; зомби-игра: с сотой, +5% урона и +10% монет за уровень, до 10). Прокачка, оружие,
/// вещи, навыки и класс остаются
enum Prestige {
    private static var rules: GameRules.Prestige { GameRules.current.prestige }
    static var requiredWave: Int { rules.requiredWave }
    static var maxLevel: Int { rules.maxLevel }

    static func canPrestige(maxWave: Int, level: Int) -> Bool { maxWave >= requiredWave && level < maxLevel }
    static func damageMultiplier(_ level: Int) -> Double { 1 + rules.damagePerLevel * Double(min(level, maxLevel)) }
    static func coinMultiplier(_ level: Int) -> Double { 1 + rules.coinsPerLevel * Double(min(level, maxLevel)) }

    /// Бонус этого уровня в процентах — для подписей; числа из пакета
    static func bonus(_ level: Int) -> (damage: Int, coins: Int) {
        (Int(((damageMultiplier(level) - 1) * 100).rounded()), Int(((coinMultiplier(level) - 1) * 100).rounded()))
    }

    /// Что это такое — одной строкой для «Рекордов»
    static var about: String {
        L("Prestige: from wave %d you can restart the waves for +%d%% damage and +%d%% coins forever. Weapons, items and upgrades stay.",
          requiredWave, bonus(1).damage, bonus(1).coins)
    }

    /// Что даст переход на этот уровень — для окна подтверждения
    static func offer(_ level: Int) -> String {
        L("Waves start from 1. Forever: +%d%% damage, +%d%% coins", bonus(level).damage, bonus(level).coins)
    }

    /// Применить престиж: волны с начала, уровень +1
    static func apply(_ data: inout ProgressionData) -> Bool {
        guard canPrestige(maxWave: data.maxWaveReached, level: data.prestige) else { return false }
        // Бестиарий помнит знакомых и после сброса волн
        data.bestiarySeen = Bestiary.knownIds(data)
        data.prestige += 1
        data.maxWaveReached = 1
        data.lastSelectedWave = 1
        return true
    }
}

/// Серия дней испытания: награда растёт на `perDay` за каждый день подряд, не больше `max` (`rules.json` → `streak`;
/// зомби-игра: +10%, до +50%). Пропуск не обнуляет серию, а откатывает на шаг за каждый пропущенный день (но не ниже 1)
enum DailyStreak {
    static func dayNumber(_ day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: c) else { return nil }
        return Int(date.timeIntervalSince1970 / 86_400)
    }

    /// Серия после получения награды сегодня
    static func next(streak: Int, lastDay: String?, today: String) -> Int {
        guard let lastDay, let last = dayNumber(lastDay), let now = dayNumber(today) else { return 1 }
        let gap = now - last
        if gap <= 0 { return max(1, streak) }
        if gap == 1 { return streak + 1 }
        return max(1, streak - (gap - 1))
    }

    static func bonus(streak: Int) -> Double {
        let s = GameRules.current.streak
        return min(s.max, s.perDay * Double(max(0, streak - 1)))
    }
}

/// Недельные задания: `perWeek` заданий на неделю (ISO-неделя), одинаковые у всех, награда — монеты по кнопке.
/// Виды, цели и награды — пакет (`rules.json` → `weekly`); что считает каждый вид — код (`Kind`)
enum WeeklyTasks {
    /// Вид задания — что считается. Raw-значения — ключи прогресса в сохранении: не менять
    /// (у `killEnemies` — прежнее имя первой игры на движке; исключение из проверки имён — `EngineNamesTests`)
    enum Kind: String, CaseIterable, Codable {
        case killEnemies = "killZombies"
        case killBosses, killElites, dailyWins, reachWave, earnCoins, findItems, runs
    }

    struct Task: Equatable {
        let kind: Kind
        let goal: Int
        let reward: Int

        var id: String { kind.rawValue }

        var title: String {
            switch kind {
            case .killEnemies: return L("Kill %d enemies", goal)
            case .killBosses: return L("Defeat %d bosses", goal)
            case .killElites: return L("Kill %d elite enemies", goal)
            case .dailyWins: return L("Complete %d daily challenges", goal)
            case .reachWave: return L("Survive %d waves in one run", goal)
            case .earnCoins: return L("Earn %d coins in runs", goal)
            case .findItems: return L("Find %d items", goal)
            case .runs: return L("Play %d runs", goal)
            }
        }
    }

    /// Ключ недели «2027-W01» (год недели по ISO, а не календарный: 31.12.2026 и 01.01.2027 — одна неделя)
    static func weekKey(_ date: Date, calendar: Calendar = isoCalendar) -> String {
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return String(format: "%04d-W%02d", c.yearForWeekOfYear ?? 0, c.weekOfYear ?? 0)
    }

    static var isoCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static func tasks(week: String) -> [Task] {
        var seed = UInt64(week.unicodeScalars.reduce(7) { $0 &* 31 &+ UInt64($1.value) })
        func next() -> Int {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % 1_000_000)
        }
        // Виды — в порядке пакета (по нему выбирает генератор); ярус — случайный из целей вида
        let weekly = GameRules.current.weekly
        var pool = weekly.tasks
        var picked: [GameRules.Weekly.Task] = []
        while picked.count < weekly.perWeek, !pool.isEmpty { picked.append(pool.remove(at: next() % pool.count)) }
        return picked.compactMap { def in
            guard let kind = Kind(rawValue: def.kind) else { return nil }
            let tier = next() % def.goals.count
            return Task(kind: kind, goal: def.goals[tier], reward: def.rewards[tier])
        }
    }

    /// Прогресс этой недели (прошлая неделя — с нуля)
    static func normalized(_ state: WeeklyState, week: String) -> WeeklyState {
        state.week == week ? state : WeeklyState(week: week)
    }

    /// Учесть событие: прибавить (или для «волн за забег» — взять максимум)
    static func record(_ kind: Kind, amount: Int, state: inout WeeklyState, week: String) {
        state = normalized(state, week: week)
        guard amount > 0 else { return }
        if kind == .reachWave {
            state.progress[kind.rawValue] = max(state.progress[kind.rawValue] ?? 0, amount)
        } else {
            state.progress[kind.rawValue, default: 0] += amount
        }
    }

    /// Забрать награду задания: только выполненное и один раз. Возвращает монеты
    static func claim(_ task: Task, data: inout ProgressionData, week: String) -> Int {
        data.weekly = normalized(data.weekly, week: week)
        guard (data.weekly.progress[task.id] ?? 0) >= task.goal, !data.weekly.claimed.contains(task.id) else { return 0 }
        data.weekly.claimed.append(task.id)
        data.coins += task.reward
        return task.reward
    }
}

struct WeeklyState: Codable, Equatable {
    var week = ""
    var progress: [String: Int] = [:]
    var claimed: [String] = []
}

/// Коллекция: найденные шаблоны вещей; за весь собранный сет — монеты, один раз (`rules.json` → `coins.setComplete`)
enum Collection {
    static var setReward: Int { GameRules.current.coins.setComplete }

    static func pieces(of set: EquipmentSetID) -> [String] {
        ItemTemplate.all.filter { $0.set == set }.map(\.id)
    }

    static func isComplete(_ set: EquipmentSetID, found: Set<String>) -> Bool {
        let all = pieces(of: set)
        return !all.isEmpty && all.allSatisfy(found.contains)
    }

    /// Отметить находку; за каждый впервые собранный сет — награда. Возвращает начисленные монеты
    @discardableResult
    static func find(_ templateId: String, data: inout ProgressionData) -> Int {
        guard !data.foundItems.contains(templateId) else { return 0 }
        data.foundItems.append(templateId)
        let found = Set(data.foundItems)
        var coins = 0
        for set in EquipmentSetID.allCases where !data.claimedSets.contains(set.rawValue) && isComplete(set, found: found) {
            data.claimedSets.append(set.rawValue)
            data.coins += setReward
            coins += setReward
        }
        return coins
    }
}
