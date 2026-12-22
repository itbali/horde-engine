import Foundation

/// Задание дня (наше, в 2.0.1 не было). Одно на календарный день, одинаковое у всех игроков в этот
/// день: ствол, особое правило и задача — продержаться несколько волн, убить врагов на время, убить
/// элиту или убить босса дня. Это отдельный режим, на прогресс он не влияет: волны, мастерство,
/// недельные задания, вещи, усиления и класс после босса не идут. Дают только монеты — с убитых и
/// награду за задание, один раз в день (`ProgressionData.dailyClaimed` — день последней награды).
/// Боссы появляются, только если задача — босс. Сложность — волна `startWave`, не выше достигнутой.
struct DailyChallenge: Equatable {
    enum Rule: String, CaseIterable {
        /// Вдвое меньше здоровья, вдвое больше урона
        case glassCannon
        /// Враги выходят двойными пачками
        case swarm
        /// Элита втрое чаще (не реже 10%)
        case eliteHunt
        /// Враги на четверть быстрее
        case rush

        /// Текст правила из пакета игры (`rules.json` → `daily.ruleTexts`), иначе общий движка
        private var packText: GameRules.Daily.RuleText? { GameContent.current.rules.daily.ruleTexts?[rawValue] }

        var title: String {
            if let text = packText { return L(text.title) }
            switch self {
            case .glassCannon: return L("GLASS CANNON")
            case .swarm: return L("SWARM")
            case .eliteHunt: return L("ELITE HUNT")
            case .rush: return L("RUSH")
            }
        }

        var details: String {
            if let text = packText { return L(text.details) }
            switch self {
            case .glassCannon: return L("Half health, double damage")
            case .swarm: return L("Enemies come in double packs")
            case .eliteHunt: return L("Three times more elite enemies")
            case .rush: return L("Enemies are 25% faster")
            }
        }
    }

    /// Задача дня
    enum Goal: Equatable {
        /// Продержаться столько волн
        case survive(waves: Int)
        /// Убить столько врагов, пока не вышло время
        case kill(count: Int, seconds: Int)
        /// Убить столько элитных врагов
        case elites(count: Int)
        /// Убить босса дня (после небольшой разминки)
        case boss(BossType)

        /// Сколько нужно набрать: волн, убийств, элиты; босс — один
        var target: Int {
            switch self {
            case .survive(let waves): return waves
            case .kill(let count, _): return count
            case .elites(let count): return count
            case .boss: return 1
            }
        }

        /// Лимит времени, с; nil — без лимита
        var timeLimit: TimeInterval? {
            if case .kill(_, let seconds) = self { return TimeInterval(seconds) }
            return nil
        }

        /// Описание в окне задания: «Убить 60 врагов за 1:40»
        var title: String {
            if case .kill(let count, let seconds) = self {
                return L("Kill %d enemies in %@", count, Self.clock(TimeInterval(seconds)))
            }
            return hudTitle
        }

        /// Строка над боем (счёт и таймер дописывает сцена)
        var hudTitle: String {
            switch self {
            case .survive(let waves): return L("Survive %d waves", waves)
            case .kill(let count, _): return L("Kill %d enemies", count)
            case .elites(let count): return L("Kill %d elite enemies", count)
            case .boss(let boss): return L("Defeat the boss: %@", boss.title)
            }
        }

        /// «1:40»
        static func clock(_ seconds: TimeInterval) -> String {
            let s = max(0, Int(seconds.rounded(.up)))
            return String(format: "%d:%02d", s / 60, s % 60)
        }
    }

    /// День «yyyy-MM-dd» (`dayKey`)
    let day: String
    let weapon: WeaponType
    let rule: Rule
    /// Волна, по которой считаются враги (сложность), не выше достигнутой
    let startWave: Int
    let goal: Goal

    /// Числа задания дня (`rules.json` → `daily`)
    private static var rules: GameRules.Daily { GameRules.current.daily }

    /// Разминка перед боссом дня: столько обычных врагов
    static var bossWarmup: Int { rules.bossWarmup }
    /// Время на задачу «убить N врагов», с
    static var killSeconds: Int { rules.kill.seconds }

    /// Монеты за задание: больше с дальних волн (без серии дней)
    var reward: Int { Self.rules.reward.int(startWave) }

    /// Награда с бонусом серии дней (`DailyStreak.bonus`)
    func reward(streak: Int) -> Int { Int((Double(reward) * (1 + DailyStreak.bonus(streak: streak))).rounded(.down)) }

    /// Стволы дня — из пакета игры (`weapons.json` → `dailyPool`), порядок важен: по нему выбирает генератор
    static var weapons: [WeaponType] { WeaponType.dailyPool }

    static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Общая таблица задания дня (`skin.json` → `gameCenter.leaderboards.daily`): день у всех меняется в полночь UTC,
    /// иначе в одной таблице соревновались бы разные задания. Без таблицы — по часовому поясу игрока, как прежде
    static var isShared: Bool { PlatformConfig.current.gameCenter?.leaderboards.daily != nil }

    static func dayKey(_ date: Date, shared: Bool = isShared) -> String {
        guard shared else { return dayString(date) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return dayString(date, calendar: calendar)
    }

    static var todayKey: String { dayKey(Date()) }

    /// Задание такое же, как у всех: волна не урезана до достигнутой. Урезанное (новичку легче) в таблицу не идёт
    var isRanked: Bool { startWave == Self.forDay(day, maxWave: .max).startWave }

    /// Сколько врагов реально убить за `seconds` на волне `wave`: доля `kill.share` того, что успеет выйти
    /// (темп спавна `WaveSystem`, пачки поздних волн и правила «Рой»), кратно `kill.roundTo`, от `kill.min` до
    /// `maxKillTarget` — его успевает и самый медленный ствол дня (зомби-игра, 90: снайперка — 62 убийства за 45 с
    /// на 25-й волне с ранней прокачкой, ~138 за 1:40)
    static func killTarget(wave: Int, rule: Rule, seconds: Int) -> Int {
        let kill = Self.rules.kill
        let interval = WaveSystem.spawnInterval(wave: wave)
        let batch = Double(Difficulty.spawnBatch(wave: wave) * (rule == .swarm ? 2 : 1))
        let spawnable = batch / interval * Double(seconds)
        return min(maxKillTarget, max(kill.min, Int((spawnable * kill.share / Double(kill.roundTo)).rounded()) * kill.roundTo))
    }

    static var maxKillTarget: Int { rules.kill.max }

    /// Задание дня. Одинаково для одной даты (свой генератор от числа дня, не системный random)
    static func forDay(_ day: String, maxWave: Int) -> DailyChallenge {
        var seed = UInt64(day.unicodeScalars.reduce(0) { $0 &* 31 &+ UInt64($1.value) })
        func next() -> Int {
            // SplitMix64
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Int((z ^ (z >> 31)) % 1_000_000)
        }
        let weapon = weapons[next() % weapons.count]
        let rule = Rule.allCases[next() % Rule.allCases.count]
        // Волна из отрезка `startWave` пакета (зомби-игра: 5–30), но не дальше достигнутой
        let r = Self.rules
        let start = max(1, min(maxWave, r.startWave.min + next() % r.startWave.count))
        let goal: Goal
        switch next() % 4 {
        case 0: goal = .survive(waves: r.surviveWaves)
        case 1: goal = .kill(count: killTarget(wave: start, rule: rule, seconds: killSeconds), seconds: killSeconds)
        case 2: goal = .elites(count: r.elites.min + next() % r.elites.count)
        default: goal = .boss(bossOfDay(startWave: start))
        }
        return DailyChallenge(day: day, weapon: weapon, rule: rule, startWave: start, goal: goal)
    }

    /// Босс той череды боссов, в которой сложность (зомби-игра: волна 7 — первый, 23 — третий)
    static func bossOfDay(startWave: Int) -> BossType {
        BossType.forWave(GameRules.current.waves.bossWave(atOrAfter: startWave))
    }

    static var today: DailyChallenge {
        forDay(todayKey, maxWave: ProgressionStore.data.maxWaveReached)
    }

    /// Награда за этот день ещё не получена
    func isUnclaimed(lastClaimed: String?) -> Bool { isUnclaimed(lastClaimed: lastClaimed, shared: Self.isShared) }

    /// Общий день (UTC) бывает раньше местного, по которому награду взяли до обновления игры: «завтра» — уже получена
    func isUnclaimed(lastClaimed: String?, shared: Bool) -> Bool {
        if shared, let last = lastClaimed.flatMap(DailyStreak.dayNumber), last - 1 == DailyStreak.dayNumber(day) { return false }
        return lastClaimed != day
    }

    /// Задание выполнено: начислить награду, если сегодня ещё не получали. Возвращает монеты (0 — уже
    /// получали). Чистая функция над данными — для тестов
    static func claim(_ challenge: DailyChallenge, data: inout ProgressionData) -> Int {
        guard challenge.isUnclaimed(lastClaimed: data.dailyClaimed) else { return 0 }
        data.dailyStreak = DailyStreak.next(streak: data.dailyStreak, lastDay: data.dailyClaimed, today: challenge.day)
        data.dailyClaimed = challenge.day
        let coins = challenge.reward(streak: data.dailyStreak)
        data.coins += coins
        return coins
    }
}
