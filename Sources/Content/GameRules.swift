import Foundation

/// Правила игры — числа геймдизайна из `content/rules.json`: темп и состав волн, когда выходят боссы и мини-боссы,
/// рост сложности и элита, монеты за события, цели забега, задание дня, недельные задания, серия дней, престиж,
/// мастерство, дроп и стартовый прогресс. Код движка их не знает: у зомби-игры свои числа, у другой игры — свои.
///
/// Все поля обязательны: опечатка или забытое поле — ошибка пакета при запуске, а не тихое число зомби-игры.
/// Формулы по волне — маленькие объекты (`Linear`, `Step`), повторяют прежний код операция в операцию
/// (порядок действий важен: слепки чисел сравниваются байт в байт).
struct GameRules: Decodable {
    let waves: Waves
    let difficulty: Difficulty
    let coins: Coins
    let runGoals: RunGoals
    let daily: Daily
    let weekly: Weekly
    let streak: Streak
    let prestige: Prestige
    let weaponMastery: Mastery
    let classMastery: Mastery
    let drops: Drops
    let progression: Progression
    /// Выбор усиления между волнами; нет — только после босса
    let perkChoice: PerkChoice?
    /// Общие потолки усилений, сочетаний и проклятий забега; нет — без потолков
    let perkCaps: PerkCaps?
    /// Незаконченный забег сохраняется, и его можно продолжить после закрытия игры (`RunSave`); нет — пропадает
    let resumeRun: Bool?
    /// Инструменты окна выбора усиления; нет — только сам выбор
    let perkTools: PerkTools?
    /// Замедление в ключевые моменты; нет — время идёт ровно
    let slowMotion: SlowMotionRules?
    /// Накал боя для слоёв музыки (`MusicMood`); nil — обычные числа
    let music: MusicRules?
    /// Забег недели, один на всех игроков (`WeeklyRun`); нет — его нет в игре
    let weeklyRun: WeeklyRun?

    /// Другие карточки (`reroll`), убрать карточку до конца забега (`ban`), отложить на следующий выбор (`hold`).
    /// Нет инструмента — нет его кнопки
    struct PerkTools: Decodable {
        let reroll: Tool?
        let ban: Tool?
        let hold: Tool?

        struct Tool: Decodable {
            /// Сколько раз за забег и сколько из них бесплатно
            let perRun: Int
            let free: Int?
            /// Цена в монетах по волне (нет — всегда бесплатно), каждый следующий раз дороже в `growth` раз
            let cost: Linear?
            let growth: Double?
        }
    }

    /// Расписание выбора усиления: после волны `first` и через каждые `every`; после босса — `afterBoss`
    struct PerkChoice: Decodable {
        let first: Int
        let every: Int
        let afterBoss: Bool?
        /// Во сколько раз чаще выпадают усиления, которых не хватает для эволюции оружия в руках (нет — не чаще)
        var evolutionBoost: Double? = nil
        /// Усиления за пропущенные волны: новый забег сразу с дальней волны начинается с нескольких выборов подряд
        var catchUp: CatchUp? = nil

        /// Один выбор за каждые `everyWaves` пропущенных волн, но не больше `max`
        struct CatchUp: Decodable {
            let everyWaves: Int
            let max: Int

            func count(startWave: Int) -> Int { min(max, Swift.max(0, startWave - 1) / everyWaves) }
        }

        /// Есть ли выбор после волны; на волне босса — один, а не два подряд
        func isDue(after wave: Int, boss: Bool) -> Bool {
            (boss && (afterBoss ?? true)) || (wave >= first && (wave - first) % every == 0)
        }
    }

    // MARK: Общие формулы

    /// По волне: `base + perWave × волна`, затем не меньше `min` и не больше `max` (нет — без предела)
    struct Linear: Decodable {
        let base: Double
        let perWave: Double
        let min: Double?
        let max: Double?

        func value(_ wave: Int) -> Double {
            var v = base + perWave * Double(wave)
            if let min { v = Swift.max(min, v) }
            if let max { v = Swift.min(max, v) }
            return v
        }

        /// Целое (дробная часть отбрасывается)
        func int(_ wave: Int) -> Int { Int(value(wave)) }
    }

    /// Ступень по волне: с волны `from` действует `value` (берётся последняя ступень, чей `from` ≤ волны)
    struct Step: Decodable {
        let from: Int
        let value: Int

        static func at(_ steps: [Step], wave: Int) -> Int {
            steps.last { $0.from <= wave }?.value ?? steps.first?.value ?? 0
        }
    }

    /// Целый отрезок «от и до» включительно
    struct IntRange: Decodable {
        let min: Int
        let max: Int
        /// Сколько значений в отрезке (для выбора `min + r % count`)
        var count: Int { Swift.max(1, max - min + 1) }
    }

    // MARK: Волны

    struct Waves: Decodable {
        /// Врагов в волне (у зомби-игры 10 + 5 × волна)
        let enemies: Linear
        /// Пауза между выходами врагов, с
        let spawnInterval: Linear
        /// Потолок живых врагов одновременно (производительность)
        let maxAlive: Int
        /// Перерыв между волнами и надпись «босс идёт», с
        let breakSeconds: Double
        let bossIntroSeconds: Double
        /// Каждая N-я волна — боссовая (босс после зачистки обычных врагов)
        let bossEvery: Int
        /// Мини-босс: на волнах, где номер % `bossEvery` == `offset`; выходит, когда выпущена доля `releaseAt` волны
        let miniBoss: MiniBoss
        /// Часть волны вылезает из земли в кадре
        let emerge: Emerge
        /// С какой волны бьющих издалека (`rangedThreat`) становится больше: вес ×(1 + perWave × (волна − fromWave)), до ×max
        let rangedRamp: Ramp

        struct MiniBoss: Decodable {
            let offset: Int
            let releaseAt: Double
        }

        struct Emerge: Decodable {
            let fromWave: Int
            /// Доля волны
            let share: Double
            /// Не ближе к герою, единиц мира
            let minDistance: Double
        }

        struct Ramp: Decodable {
            let fromWave: Int
            let perWave: Double
            let max: Double
        }

        // Расписание боссов: все места, где важно «каждая N-я волна», идут через эти функции

        func isBossWave(_ wave: Int) -> Bool { wave % bossEvery == 0 }
        func isMiniBossWave(_ wave: Int) -> Bool { wave % bossEvery == miniBoss.offset }
        /// Номер большого босса волны в ротации, с нуля
        func bossIndex(wave: Int) -> Int { Swift.max(1, wave / bossEvery) - 1 }
        /// Номер мини-босса волны в ротации, с нуля
        func miniBossIndex(wave: Int) -> Int { (Swift.max(miniBoss.offset, wave) - miniBoss.offset) / bossEvery }
        /// Волна `index`-го большого босса и мини-босса (с нуля)
        func bossWave(index: Int) -> Int { (index + 1) * bossEvery }
        func miniBossWave(index: Int) -> Int { miniBoss.offset + index * bossEvery }
        /// Ближайшая боссовая волна строго после `wave`
        func nextBossWave(after wave: Int) -> Int { (wave / bossEvery + 1) * bossEvery }
        /// Боссовая волна не раньше `wave` (и не раньше первой)
        func bossWave(atOrAfter wave: Int) -> Int { Swift.max(bossEvery, (wave + bossEvery - 1) / bossEvery * bossEvery) }
        /// Последняя боссовая волна не позже `wave` (0 — ещё не было)
        func bossWave(atOrBefore wave: Int) -> Int { wave / bossEvery * bossEvery }
        /// Ближайшая волна мини-босса строго после `wave`
        func nextMiniBossWave(after wave: Int) -> Int {
            let decade = wave / bossEvery * bossEvery
            return wave % bossEvery < miniBoss.offset ? decade + miniBoss.offset : decade + bossEvery + miniBoss.offset
        }
    }

    // MARK: Сложность

    struct Difficulty: Decodable {
        /// HP и урон врагов +доля за каждую волну после первой
        let perWave: Double
        /// С этой волны — квадратичная добавка `lateQuadratic × (волна − lateStart)²` (к урону — её доля `lateDamageShare`)
        /// и пачки при спавне: +1 враг за такт каждые `batchEvery` волн
        let lateStart: Int
        let lateQuadratic: Double
        let lateDamageShare: Double
        let batchEvery: Int
        let elite: Elite

        struct Elite: Decodable {
            /// Шанс: с волны `fromWave` +`perWave` за волну, не больше `maxChance`
            let fromWave: Int
            let perWave: Double
            let maxChance: Double
            /// Множители элиты: здоровье, урон, размер, монеты
            let hp: Double
            let damage: Double
            let scale: Double
            let coins: Int
        }
    }

    // MARK: Монеты

    struct Coins: Decodable {
        /// За большого босса и мини-босса (до Greed и прочих множителей)
        let boss: Int
        let miniBoss: Int
        /// За бонусного врага события (`golden` в enemies.json)
        let golden: Linear
        /// За призванного или поднятого врага и за половинку делящегося
        let minion: Int
        let split: Int
        /// Потолок общего множителя монет (Greed × серия убийств × усиление × престиж)
        let maxMultiplier: Double
        /// Серия убийств: +`step` за каждые `every` убийств подряд, прибавка не больше `max`
        let combo: Combo
        /// За собранный комплект вещей (один раз)
        let setComplete: Int
        /// Сколько монет в одной упавшей монетке — случайно; нет поля — сколько задано врагу или ящику
        let drop: Drop?

        struct Drop: Decodable {
            let min: Int
            let max: Int

            /// От `min` до `max` вместо `fixed`, но не больше его: детёныш за 2 монеты не станет выгоднее взрослого
            func roll(_ fixed: Int, using rng: inout some RandomNumberGenerator) -> Int {
                let top = Swift.min(max, fixed)
                return top > min ? Int.random(in: min...top, using: &rng) : top
            }
        }

        struct Combo: Decodable {
            let every: Int
            let step: Double
            let max: Double
        }
    }

    // MARK: Цели забега

    struct RunGoals: Decodable {
        /// Награда по стартовой волне
        let reward: Linear
        /// «Дойти до волны»: на столько дальше стартовой
        let reachAhead: Int
        /// «Убить N врагов» по стартовой волне
        let kills: Linear
        /// «Убить N элитных» — со стартовой волны `elitesFromWave`, N по ступеням
        let elitesFromWave: Int
        let elites: [Step]
        /// «Убить босса» — если боссовая волна не дальше стольких волн (или старт на ней)
        let bossWithin: Int
    }

    // MARK: Задание дня

    struct Daily: Decodable {
        /// Награда по волне сложности
        let reward: Linear
        /// Волна сложности — случайная в отрезке, не дальше достигнутой
        let startWave: IntRange
        /// «Продержаться N волн»
        let surviveWaves: Int
        /// «Убить N врагов за `seconds`»
        let kill: Kill
        /// «Убить N элитных»
        let elites: IntRange
        /// Обычных врагов перед боссом дня
        let bossWarmup: Int
        /// Названия и описания особых правил дня под игру (ключи перевода): `{"glassCannon": {"title", "details"}}`.
        /// Незаданное — общие слова движка (GLASS CANNON, SWARM, ELITE HUNT, RUSH)
        let ruleTexts: [String: RuleText]?

        struct RuleText: Decodable {
            let title: String
            let details: String
        }

        /// N — доля `share` того, что успеет выйти, кратно `roundTo`, в пределах `min`…`max`
        struct Kill: Decodable {
            let seconds: Int
            let share: Double
            let roundTo: Int
            let min: Int
            let max: Int
        }
    }

    // MARK: Недельные задания

    struct Weekly: Decodable {
        /// Заданий на неделю
        let perWeek: Int
        /// Виды заданий (порядок важен: по нему выбирает генератор недели) и ярусы: цель и награда
        let tasks: [Task]

        struct Task: Decodable {
            /// Вид — блок движка (`WeeklyTasks.Kind`: что считается)
            let kind: String
            let goals: [Int]
            let rewards: [Int]
        }
    }

    /// Серия дней задания дня: +`perDay` награды за день подряд, не больше `max`
    struct Streak: Decodable {
        let perDay: Double
        let max: Double
    }

    /// Престиж: с волны `requiredWave` — волны заново ради бонуса за уровень, до `maxLevel`
    struct Prestige: Decodable {
        let requiredWave: Int
        let maxLevel: Int
        let damagePerLevel: Double
        let coinsPerLevel: Double
    }

    /// Мастерство: уровни за убийства (пороги по порядку), +доля урона за уровень
    struct Mastery: Decodable {
        let thresholds: [Int]
        let damagePerLevel: Double
    }

    // MARK: Дроп

    struct Drops: Decodable {
        /// С убитого врага: бросок 0…1, первая строка, где бросок < `below` (`medkit` — аптечка, `ammo` — патроны)
        let onKill: [Roll]
        /// Ящик поддержки рядом с героем раз в `everySeconds` (аптечка, патроны или `coins` монет)
        let supportCrate: SupportCrate
        /// Разбитый ящик или препятствие с добычей: бросок 0…1, первая строка, где бросок < `below`
        let crate: Crate
        let items: Items
        /// Что даёт ящик патронов; нет поля — только полный магазин
        let ammo: Ammo?

        /// Ящик патронов бесполезен в ближнем бою: пакет может убрать его или дать вместе с перезарядкой что-то на время
        struct Ammo: Decodable {
            /// `reload` — перезарядка, `nothing` — не падает ниоткуда, `buff` — ещё и бафф героя, `boost` — ещё и урон и скорость атаки
            enum Gives: String, Decodable { case reload, nothing, buff, boost }

            let gives: Gives
            /// Бафф (`PlayerBuff`) для `gives: buff`
            let buff: String?
            /// Множители для `gives: boost`
            let damage: Double?
            let attackSpeed: Double?
            let seconds: Double?
            /// Надпись над героем при подборе (ключ перевода); у баффа — по умолчанию его название
            let title: String?
            /// Значок в ряду баффов на экране боя и в инвентаре для `boost` — картинка из `buffs/`
            let icon: String?

            static let defaultIcon = "hd_infinitive_ammo"

            func validate() throws {
                func bad(_ why: String) -> ContentError { .badFile("rules", "drops.ammo: " + why) }
                guard gives == .buff || gives == .boost else { return }
                guard let seconds, seconds > 0 else { throw bad("нужно seconds > 0") }
                if gives == .buff {
                    guard let buff else { throw bad("нужен buff") }
                    if PlayerBuff(rawValue: buff) == nil { throw ContentError.unknownID("rules.drops.ammo.buff", buff) }
                } else {
                    let mults = [damage ?? 1, attackSpeed ?? 1]
                    if mults.contains(where: { $0 < 1 }) || mults.allSatisfy({ $0 == 1 }) { throw bad("damage и attackSpeed — от 1, хотя бы одно больше") }
                    if title?.isEmpty ?? true { throw bad("нужен title — название усиления") }
                }
            }
        }

        static let shape = PackShape.object([
            "onKill": .any, "supportCrate": .any, "crate": .any, "items": .any,
            "ammo": .fields("gives", "buff", "damage", "attackSpeed", "seconds", "title", "icon"),
        ])

        struct Roll: Decodable {
            let drop: String
            let below: Double
        }

        struct SupportCrate: Decodable {
            let everySeconds: Double
            let coins: Int
        }

        /// `rolls[].drop`: `item` — вещь редкостей `itemRarities` (в задании дня вещей нет — берётся следующая строка),
        /// `chest` — сундук баффа, `supply` — аптечка, патроны или `coins` монет; бросок дальше всех строк — пусто
        struct Crate: Decodable {
            let rolls: [Roll]
            let itemRarities: [ItemRarity]
            let coins: Int

            static let kinds: Set<String> = ["item", "chest", "supply"]

            /// Что выпало при броске `roll`; `items: false` — вещи не выпадают (строка `item` пропускается)
            func drop(roll: Double, items: Bool) -> String? {
                rolls.first { roll < $0.below && (items || $0.drop != "item") }?.drop
            }
        }

        struct Items: Decodable {
            /// Вещей в среднем за волну (шанс с врага — это / врагов в волне)
            let perWave: Linear
            /// Качество вещи: ×(1 ± spread)
            let modifierSpread: Double
            /// Редкости вещей с обычных врагов и с мини-босса
            let fromEnemies: [ItemRarity]
            let fromMiniBoss: [ItemRarity]
            /// Босс: от `min` до `max` вещей; первая — комплектная, с шансом `ownClassSet` — из комплектов класса героя
            let boss: Boss

            struct Boss: Decodable {
                let min: Int
                let max: Int
                let ownClassSet: Double
            }
        }

        static let rollKinds: Set<String> = ["medkit", "ammo"]

        /// Что выпало с врага при броске `roll` (nil — ничего)
        func onKill(roll: Double) -> String? { onKill.first { roll < $0.below }?.drop }
    }

    // MARK: Прогресс

    struct Progression: Decodable {
        /// Навыки в новом сохранении: id → сколько штук, и кнопки боя
        let skills: [String: Int]
        let skillLoadout: [String]
        /// Ярусы развилок класса (волна) по порядку и цена смены выбора на каждом
        let specTiers: [Int]
        let respecCosts: [Int]
    }

    /// Проверка ссылок и чисел (вызывает `GameContent`; `skills` — id навыков пакета)
    func validate(skills: Set<String>) throws {
        func bad(_ why: String) -> ContentError { .badFile("rules", why) }
        if waves.bossEvery < 1 { throw bad("waves.bossEvery < 1") }
        if waves.miniBoss.offset <= 0 || waves.miniBoss.offset >= waves.bossEvery {
            throw bad("waves.miniBoss.offset — от 1 до bossEvery − 1")
        }
        if difficulty.batchEvery < 1 { throw bad("difficulty.batchEvery < 1") }
        if coins.combo.every < 1 { throw bad("coins.combo.every < 1") }
        if let d = coins.drop, d.min < 1 || d.max < d.min { throw bad("coins.drop: 1 ≤ min ≤ max") }
        if runGoals.elites.isEmpty { throw bad("runGoals.elites пуст") }
        if daily.kill.roundTo < 1 { throw bad("daily.kill.roundTo < 1") }
        if weekly.tasks.count < weekly.perWeek { throw bad("weekly: заданий меньше, чем perWeek") }
        for t in weekly.tasks {
            if WeeklyTasks.Kind(rawValue: t.kind) == nil { throw ContentError.unknownID("rules.weekly.tasks (WeeklyTasks.Kind)", t.kind) }
            if t.goals.isEmpty || t.goals.count != t.rewards.count { throw bad("weekly.\(t.kind): goals и rewards — одной длины, не пустые") }
        }
        for r in drops.onKill where !Drops.rollKinds.contains(r.drop) { throw ContentError.unknownID("rules.drops.onKill", r.drop) }
        for r in drops.crate.rolls where !Drops.Crate.kinds.contains(r.drop) { throw ContentError.unknownID("rules.drops.crate", r.drop) }
        try drops.ammo?.validate()
        if drops.items.boss.min < 1 || drops.items.boss.max < drops.items.boss.min { throw bad("drops.items.boss: 1 ≤ min ≤ max") }
        if weaponMastery.thresholds.isEmpty || classMastery.thresholds.isEmpty { throw bad("пороги мастерства пусты") }
        if let c = perkChoice, c.first < 1 || c.every < 1 { throw bad("perkChoice: first и every — не меньше 1") }
        if let c = perkChoice?.catchUp, c.everyWaves < 1 || c.max < 1 { throw bad("perkChoice.catchUp: everyWaves и max — не меньше 1") }
        for tool in PerkTool.allCases {
            guard let rule = perkTools?.rule(tool) else { continue }
            if rule.perRun < 1 || (rule.free ?? 0) < 0 || (rule.growth ?? 1) < 1 {
                throw bad("perkTools.\(tool.rawValue): perRun ≥ 1, free ≥ 0, growth ≥ 1")
            }
        }
        try slowMotion?.validate()
        if (music?.crowd ?? 1) < 1 || (music?.radius ?? 1) <= 0 { throw bad("music: crowd ≥ 1, radius > 0") }
        let p = progression
        if p.specTiers.isEmpty || p.specTiers != p.specTiers.sorted() { throw bad("progression.specTiers — по возрастанию, не пусто") }
        if p.respecCosts.count != p.specTiers.count { throw bad("progression.respecCosts — по цене на ярус specTiers") }
        for id in Array(p.skills.keys) + p.skillLoadout where !skills.contains(id) {
            throw ContentError.unknownID("rules.progression (skills.json)", id)
        }
    }
}

extension GameRules {
    /// Правила этого запуска
    static var current: GameRules { GameContent.current.rules }
}
