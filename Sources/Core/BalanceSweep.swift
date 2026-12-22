#if DEBUG
import SpriteKit

/// Массовый прогон баланса: сотни коротких забегов подряд без отрисовки, бот один на всех (`BenchPilot`). Запускает его
/// тест (`BalanceSweepTests`), а тот — `scripts/balance/sweep.py`: делит случаи между симуляторами и собирает отчёт
enum BalanceSweep {
    /// Настройка прогона (JSON из переменной окружения `SWEEP`)
    struct Config: Decodable {
        /// Что сравнивать: `weapons`, `perks`, `classes`, `world` (погода и время суток — `world.json`), `encounters`, `companions`,
        /// `weekly` (забеги этой и следующих недель: не достался ли какой-то неделе слабый или непобедимый герой)
        var groups: [String] = ["weapons", "perks", "classes"]
        /// Повторов каждого случая
        var runs = 4
        /// Игровых секунд в забеге
        var seconds: Double = 150
        /// Стартовые волны: на первой видно слабое, на поздних — сильное
        var waves: [Int] = [1, 10]
        /// Прокачка Арсенала по стартовой волне: `{"10": {"ballistics": 5}}`
        var upgrades: [String: [String: Int]] = [:]
        /// Оружие, с которым проверяются усиления и классы; нет — стартовое
        var weapon: String?
        /// Только эти id (пусто — все)
        var only: [String] = []
        var shard = 0
        var shards = 1

        private enum Keys: String, CodingKey { case groups, runs, seconds, waves, upgrades, weapon, only, shard, shards }
        init() {}
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            groups = try c.decodeIfPresent([String].self, forKey: .groups) ?? groups
            runs = try c.decodeIfPresent(Int.self, forKey: .runs) ?? runs
            seconds = try c.decodeIfPresent(Double.self, forKey: .seconds) ?? seconds
            waves = try c.decodeIfPresent([Int].self, forKey: .waves) ?? waves
            upgrades = try c.decodeIfPresent([String: [String: Int]].self, forKey: .upgrades) ?? upgrades
            weapon = try c.decodeIfPresent(String.self, forKey: .weapon)
            only = try c.decodeIfPresent([String].self, forKey: .only) ?? only
            shard = try c.decodeIfPresent(Int.self, forKey: .shard) ?? shard
            shards = try c.decodeIfPresent(Int.self, forKey: .shards) ?? shards
        }
    }

    struct Case: Encodable, Equatable {
        let group: String
        let id: String
        let weapon: String
        var classID: String?
        var perks: [String] = []
        /// Погода и время суток на весь забег; в остальных группах их нет
        var field: [String] = []
        /// Встреча волны (`encounters.json`), которую бот должен сыграть
        var encounter: String?
        /// Спутник и его уровень
        var companion: String?
        var companionLevel = 1
        let wave: Int
        let run: Int
    }

    struct Result: Encodable {
        let test: Case
        /// Прожито игровых секунд и погиб ли герой
        let seconds: Double
        let died: Bool
        /// Пройдено волн с долей текущей
        let progress: Double
        let kills: Int
        /// Заработано монет
        let coins: Int
        /// Нанесённый урон (без лишнего по добитым) и полученный
        let dealt: Int
        let taken: Int
        let takenBy: [String: Int]
        /// Сколько здоровья было всего — урон считается в долях
        let maxHP: Int
        /// Встреча: won, lost; nil — не дошёл до неё или погиб раньше
        var outcome: String?
    }

    private(set) static var isRunning = false

    /// Все случаи прогона по порядку. У усилений первый — `control`: то же самое без усиления
    static func cases(_ config: Config) -> [Case] {
        let pack = GameContent.current
        let base = config.weapon.flatMap(WeaponType.init(rawValue:)) ?? .starting
        func wanted(_ id: String) -> Bool { config.only.isEmpty || config.only.contains(id) }
        var out: [Case] = []
        if config.groups.contains("weekly"), let rules = GameRules.current.weeklyRun {
            for week in weeks(config) {
                let weekly = WeeklyRun.forWeek(week, rules: rules)
                for run in 0..<config.runs {
                    out.append(Case(group: "weekly", id: week, weapon: weekly.weapons.map(\.rawValue).joined(separator: "+"),
                                    classID: weekly.playerClass?.rawValue, wave: weekly.startWave, run: run))
                }
            }
        }
        for wave in config.waves {
            for run in 0..<config.runs {
                if config.groups.contains("weapons") {
                    for w in WeaponType.allCases where wanted(w.rawValue) {
                        out.append(Case(group: "weapons", id: w.rawValue, weapon: w.rawValue, wave: wave, run: run))
                    }
                }
                if config.groups.contains("perks") {
                    out.append(Case(group: "perks", id: "control", weapon: base.rawValue, wave: wave, run: run))
                    for p in pack.perks where wanted(p.id) {
                        // Усиление под другой вид оружия проверяется на первом подходящем стволе — со своим контролем не
                        // сравнить, поэтому пропускаем
                        if let kind = p.weapons, (base.def.melee != nil) != (kind == .melee) { continue }
                        out.append(Case(group: "perks", id: p.id, weapon: base.rawValue,
                                        perks: (p.requires ?? []) + Array(repeating: p.id, count: p.maxStacks), wave: wave, run: run))
                    }
                }
                if config.groups.contains("classes") {
                    out.append(Case(group: "classes", id: "none", weapon: base.rawValue, wave: wave, run: run))
                    for c in PlayerClass.allCases where wanted(c.rawValue) {
                        out.append(Case(group: "classes", id: c.rawValue, weapon: base.rawValue, classID: c.rawValue, wave: wave, run: run))
                    }
                }
                if config.groups.contains("world"), let world = pack.world {
                    out.append(Case(group: "world", id: "clear", weapon: base.rawValue, wave: wave, run: run))
                    for c in (world.dayCycle?.phases ?? []) + (world.weather?.kinds ?? []) where c.isNotable && wanted(c.id) {
                        out.append(Case(group: "world", id: c.id, weapon: base.rawValue, field: [c.id], wave: wave, run: run))
                    }
                }
                if config.groups.contains("companions"), !Companions.all.isEmpty {
                    out.append(Case(group: "companions", id: "none", weapon: base.rawValue, wave: wave, run: run))
                    for c in Companions.all where wanted(c.id) {
                        for level in Set([1, Companions.maxLevel]).sorted() {
                            out.append(Case(group: "companions", id: "\(c.id)@\(level)", weapon: base.rawValue, companion: c.id, companionLevel: level,
                                            wave: wave, run: run))
                        }
                    }
                }
                if config.groups.contains("encounters") {
                    for e in pack.encounters?.kinds ?? [] where e.kind.isTask && wanted(e.id) {
                        out.append(Case(group: "encounters", id: e.id, weapon: base.rawValue, perks: usualPerks(before: wave, weapon: base, run: run),
                                        encounter: e.id, wave: wave, run: run))
                    }
                }
            }
        }
        return out.enumerated().filter { $0.offset % max(1, config.shards) == config.shard }.map(\.element)
    }

    /// Эта неделя и одиннадцать следующих — или названные в `only`
    private static func weeks(_ config: Config) -> [String] {
        let named = config.only.filter { $0.contains("-W") }
        return named.isEmpty ? (0..<12).map { WeeklyRun.weekKey(Date(timeIntervalSinceNow: Double($0) * 7 * 86_400)) } : named
    }

    /// Усиления, которые игрок уже взял бы к этой волне: столько же выборов, карточка — первая из предложенных.
    /// Задачу меряем обычным героем, а не голым
    static func usualPerks(before wave: Int, weapon: WeaponType, run: Int) -> [String] {
        let rules = GameRules.current
        var rng = RunSeed.generator(UInt64(run), "sweep", wave)
        var taken: [RunPerk] = []
        for w in 1..<max(1, wave) {
            let boss = rules.waves.isBossWave(w)
            guard rules.perkChoice?.isDue(after: w, boss: boss) ?? boss,
                  let perk = RunPerk.offer(taken: taken, loadout: [weapon], using: &rng).first else { continue }
            taken.append(perk)
        }
        return taken.map(\.rawValue)
    }

    /// Прогнать случаи по очереди. Сохранение игрока на время прогона подменяется и возвращается
    static func run(_ config: Config, each: (Result) -> Void) {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let progress = ProgressionStore.data, inventory = InventoryStore.data
        isRunning = true
        defer {
            isRunning = false
            Bench.bot = nil
            Bench.pilot = nil
            ProgressionStore.data = progress
            InventoryStore.data = inventory
        }
        for test in cases(config) {
            autoreleasepool { each(run(test, config: config, device: device)) }
        }
    }

    private static func run(_ test: Case, config: Config, device: MTLDevice) -> Result {
        var data = ProgressionData()
        data.tutorialComplete = true
        data.classSelected = true
        data.selectedClass = test.classID
        data.maxWaveReached = test.wave
        data.unlockedWeapons = [test.weapon]
        data.weaponLoadout = [test.weapon]
        data.upgradeLevels = config.upgrades[String(test.wave)] ?? [:]
        if let id = test.companion {
            data.companion = id
            data.companions = [id: Companions.kills(for: test.companionLevel)]
        }
        ProgressionStore.data = data
        InventoryStore.reset()
        // Усиления и события бот не берёт: меняется ровно одно — то, что проверяем
        // (в забеге недели сравниваются недели, и усиления решают — берёт лучшие)
        let weekly = test.group == "weekly" ? GameRules.current.weeklyRun.map { WeeklyRun.forWeek(test.id, rules: $0) } : nil
        Bench.bot = BenchBot(style: weekly == nil ? .none : .best, seed: UInt64(test.run))
        Bench.pilot = BenchPilot()
        Bench.encounter = nil
        Bench.time = 0; Bench.dealt = 0; Bench.taken = 0; Bench.waveStart = (0, 0, 0)

        let size = CGSize(width: 844, height: 390)
        let view = SKView(frame: CGRect(origin: .zero, size: size))
        let state = RunState()
        state.perks = test.perks.compactMap(RunPerk.init(rawValue:))
        let scene = weekly.map { GameScene(size: size, weekly: $0) } ?? GameScene(size: size, startWave: test.wave, run: state)
        // Погода у забега недели своя, в остальных случаях — только заданная
        if weekly == nil { scene.devField = test.field }
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        let renderer = SKRenderer(device: device)
        scene.scaleMode = .aspectFit
        renderer.scene = scene
        scene.size = size
        scene.isPaused = false

        var time = CACurrentMediaTime()
        let start = time
        var died = false
        // Запас по кадрам: окно, которое бот не закрыл, не должно подвесить прогон
        while scene.elapsed < config.seconds, time - start < config.seconds * 2 + 30 {
            time += 1.0 / 60
            // Встреча — через три секунды от начала, как в игре; сыграна — забег дальше не нужен
            if let id = test.encounter, scene.encounter == nil {
                if Bench.encounter != nil { break }
                if scene.elapsed >= 3, let def = GameContent.current.encounters?.kinds.first(where: { $0.id == id }) {
                    if scene.elapsed > 100 { break }
                    scene.startEncounter(def)
                }
            }
            autoreleasepool { renderer.update(atTime: time) }
            if scene.player.hp <= 0 { died = true; break }
        }
        let wave = scene.waves
        let result = Result(test: test, seconds: scene.elapsed, died: died,
                            progress: Double(wave.wave - test.wave) + Double(wave.hostilesKilled) / Double(max(1, wave.total)),
                            kills: scene.kills, coins: scene.runCoins, dealt: Bench.dealt, taken: scene.benchTaken,
                            takenBy: scene.player.benchTakenBySource, maxHP: scene.player.maxHP, outcome: Bench.encounter)
        renderer.scene = nil
        view.presentScene(nil)
        scene.removeAllChildren()
        scene.removeAllActions()
        return result
    }
}
#endif
