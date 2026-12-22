import SpriteKit
import XCTest
@testable import HordeEngine

/// Погода и время суток (`world.json`): расписание, влияние на бой, вид. Данные — свои: пакет игры может ничего из этого не
/// включать; его собственный файл проверяет загрузка пакета
class WorldTests: XCTestCase {
    private func condition(_ json: String) throws -> FieldCondition { try JSONDecoder().decode(FieldCondition.self, from: Data(json.utf8)) }

    /// Пакет игры со своим `world.json`
    private func pack(world: String?) throws -> GameContent {
        try GameContent { name in name == "world" ? world.map { Data($0.utf8) } : AssetStore.packData(name) }
    }

    private func world(_ json: String) throws -> WorldFile { try XCTUnwrap(try pack(world: json).world) }

    private let rain = #"{"id": "rain", "title": "Rain", "details": "d", "statuses": {"burn": 0.5}, "hero": {"extraChain": 1}}"#

    // MARK: Файл

    func testNoFileMeansNothing() throws {
        XCTAssertNil(try pack(world: nil).world)
        let none = FieldModifiers()
        XCTAssertEqual([none.enemyHP, none.enemyDamage, none.enemySpeed], [1, 1, 1])
        XCTAssertEqual([none.elite, none.loot], [1, 1])
        XCTAssertTrue(none.statuses.isEmpty && none.weights.isEmpty && none.hero.isEmpty)
        XCTAssertNil(WorldClock.phase(wave: 5, cycle: nil))
        XCTAssertNil(WorldClock.weather(wave: 5, map: "x", seed: 1, rules: nil))
    }

    func testMistakesAreErrors() {
        func weather(_ kind: String, first: Int = 1, chance: Double = 1, waves: Int = 1) -> String {
            #"{"weather": {"first": \#(first), "chance": \#(chance), "waves": \#(waves), "kinds": [\#(kind)]}}"#
        }
        let bad: [(String, String)] = [
            ("опечатка в поле", weather(#"{"id": "a", "title": "A", "loook": {}}"#)),
            ("опечатка внутри вида", weather(#"{"id": "a", "title": "A", "look": {"fogAlfa": 0.1}}"#)),
            ("нет такого статуса", weather(#"{"id": "a", "title": "A", "details": "d", "statuses": {"wet": 2}}"#)),
            ("нет такого врага", weather(#"{"id": "a", "title": "A", "details": "d", "enemies": {"weights": {"nobody": 2}}}"#)),
            ("нет такой карты", weather(#"{"id": "a", "title": "A", "maps": ["nowhere"]}"#)),
            ("меняет бой молча", weather(#"{"id": "a", "title": "A", "loot": 2}"#)),
            ("здоровье героя", weather(#"{"id": "a", "title": "A", "details": "d", "hero": {"maxHpMult": 2}}"#)),
            ("тьма без просвета", weather(#"{"id": "a", "title": "A", "look": {"shade": {"color": [0, 0, 0], "alpha": 1, "light": 300}}}"#)),
            ("шанс больше 1", weather(rain, chance: 1.5)),
            ("срок 0 волн", weather(rain, waves: 0)),
            ("два одинаковых id", weather(rain + ", " + rain)),
            ("фаза без срока", #"{"dayCycle": {"phases": [{"id": "day", "title": "Day"}]}}"#),
        ]
        for (why, json) in bad { XCTAssertThrowsError(try pack(world: json), why) }
        XCTAssertNoThrow(try pack(world: weather(rain)))
    }

    // MARK: Расписание

    func testPhasesGoRound() throws {
        let cycle = try world(#"{"dayCycle": {"phases": [{"id": "day", "title": "Day", "waves": 3}, {"id": "dusk", "title": "Dusk", "waves": 1}, {"id": "night", "title": "Night", "waves": 2}]}}"#).dayCycle
        let ids = (1...13).compactMap { WorldClock.phase(wave: $0, cycle: cycle)?.condition.id }
        XCTAssertEqual(ids, ["day", "day", "day", "dusk", "night", "night", "day", "day", "day", "dusk", "night", "night", "day"])
        XCTAssertEqual((1...6).compactMap { WorldClock.phase(wave: $0, cycle: cycle)?.wavesLeft }, [3, 2, 1, 1, 2, 1])
    }

    func testWeatherHoldsForItsTermAndDoesNotReroll() throws {
        let rules = try world(#"{"weather": {"first": 3, "chance": 0.5, "waves": 4, "kinds": [\#(rain), {"id": "fog", "title": "Fog"}, {"id": "snow", "title": "Snow", "minWave": 50}]}}"#).weather
        func id(_ wave: Int, _ seed: UInt64) -> String? { WorldClock.weather(wave: wave, map: "m", seed: seed, rules: rules)?.condition.id }
        var seen: [String: Int] = [:]
        for seed in 0..<400 as Range<UInt64> {
            XCTAssertNil(id(2, seed), "до first погоды нет")
            // Весь срок — одна и та же, сколько ни спрашивай
            XCTAssertEqual(Set((3...6).map { id($0, seed) }).count, 1)
            XCTAssertEqual(id(5, seed), id(5, seed))
            seen[id(3, seed) ?? "нет", default: 0] += 1
        }
        XCTAssertNil(seen["snow"], "до своей волны не выпадает")
        XCTAssertEqual(Double(seen["нет"] ?? 0) / 400, 0.5, accuracy: 0.1)
        XCTAssertEqual(Double(seen["rain"] ?? 0) / 400, 0.25, accuracy: 0.1)
        XCTAssertEqual(WorldClock.weather(wave: 4, map: "m", seed: seed(rules, day: 4), rules: rules)?.wavesLeft, 3)
        // Разные забеги — разная погода
        XCTAssertGreaterThan(Set((0..<50).map { id(3, $0) }).count, 1)
    }

    private func seed(_ rules: WorldFile.Weather?, day: Int) -> UInt64 {
        (0..<100).first { WorldClock.weather(wave: day, map: "m", seed: $0, rules: rules) != nil } ?? 0
    }

    func testWeatherKeepsToItsMaps() throws {
        let map = GameContent.current.biomes.biomes[0].name
        let rules = try world(#"{"weather": {"first": 1, "chance": 1, "waves": 1, "kinds": [{"id": "fog", "title": "Fog", "maps": ["\#(map)"]}]}}"#).weather
        XCTAssertNotNil(WorldClock.weather(wave: 1, map: map, seed: 7, rules: rules))
        XCTAssertNil(WorldClock.weather(wave: 1, map: "elsewhere", seed: 7, rules: rules))
    }

    /// Ряды зерна независимы и не меняются от версии к версии: по ним у всех совпадает забег недели
    func testSeedStreamsAreStable() {
        func first(_ stream: String, _ index: Int) -> UInt64 {
            var g = RunSeed.generator(42, stream, index)
            return g.next()
        }
        XCTAssertEqual(first("weather", 1), first("weather", 1))
        XCTAssertEqual(Set([first("weather", 1), first("weather", 2), first("perks", 1), first("perks", 2)]).count, 4)
        XCTAssertEqual(first("weather", 1), 653_165_336_338_741_436)
    }

    func testSeedIsSavedAndOldSavesStillOpen() throws {
        let run = RunState()
        run.seed = .max - 3
        var save = RunSave(pack: "p", date: Date(), playerClass: nil, prestige: 0, weapons: ["w"], weaponIndex: 0, wave: 3, hp: 1, maxHP: 2,
                           perks: [], evolved: [:], curses: [], lastEvent: nil, announced: [], goal: nil, goalProgress: 0, goalDone: false,
                           firstWave: 1, countedForWeekly: false, revived: false, pending: nil, afterBoss: nil, tools: PerkToolState(),
                           kills: 0, coins: 0, bosses: 0, seconds: 0, segment: nil, seed: run.seed)
        let back = try JSONDecoder().decode(RunSave.self, from: JSONEncoder().encode(save))
        XCTAssertEqual(RunState(save: back).seed, run.seed)
        save.seed = nil
        XCTAssertNoThrow(try JSONDecoder().decode(RunSave.self, from: JSONEncoder().encode(save)))
    }

    // MARK: Бой

    func testConditionsMultiply() throws {
        let night = try condition(#"{"id": "n", "title": "N", "details": "d", "loot": 2, "enemies": {"hp": 1.5, "speed": 1.2, "elite": 2, "weights": {"a": 2}}, "statuses": {"burn": 0.5}}"#)
        let snow = try condition(#"{"id": "s", "title": "S", "details": "d", "enemies": {"speed": 0.5, "weights": {"a": 3}}, "statuses": {"burn": 0.5, "slow": 2}}"#)
        let both = FieldModifiers([night, snow])
        XCTAssertEqual(both.enemyHP, 1.5, accuracy: 0.001)
        XCTAssertEqual(both.enemySpeed, 0.6, accuracy: 0.001)
        XCTAssertEqual([both.elite, both.loot], [2, 2])
        XCTAssertEqual(both.statuses, [.burn: 0.25, .slow: 2])
        XCTAssertEqual(both.weights, ["a": 6])
    }

    func testEnemiesAreBornIntoTheWeather() throws {
        let type = EnemyType.allCases[0]
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)
        func average() -> (hp: Double, speed: Double) {
            let all = (0..<200).map { _ in EnemyEntity(type: type, wave: 40, target: hero, isElite: true) }
            return (all.map { Double($0.maxHP) }.reduce(0, +) / 200,
                    all.compactMap { $0.component(ofType: ChaseComponent.self).map { Double($0.speed) } }.reduce(0, +) / 200)
        }
        let plain = average()
        hero.field = FieldModifiers([try condition(#"{"id": "n", "title": "N", "details": "d", "enemies": {"hp": 3, "speed": 0.5}, "statuses": {"burn": 0.5, "slow": 0}}"#)])
        let night = average()
        XCTAssertEqual(night.hp / plain.hp, 3, accuracy: 0.25)
        XCTAssertEqual(night.speed / plain.speed, 0.5, accuracy: 0.01)

        let enemy = EnemyEntity(type: type, wave: 40, target: hero, isElite: true)
        enemy.receiveStatus(.burn, duration: 4)
        enemy.receiveStatus(.slow, duration: 4)
        XCTAssertEqual(enemy.statuses.active[.burn]?.remaining ?? 0, 2, accuracy: 0.01)
        XCTAssertNil(enemy.statuses.active[.slow], "множитель 0 — статус не держится вовсе")
        hero.statuses.apply(.burn, duration: 4)
        XCTAssertEqual(hero.statuses.active[.burn]?.remaining ?? 0, 2, accuracy: 0.01)
        hero.field = FieldModifiers()
        hero.statuses.apply(.burn, duration: 4)
        XCTAssertEqual(hero.statuses.active[.burn]?.remaining ?? 0, 4, accuracy: 0.01, "погода кончилась — как раньше")
    }

    // MARK: Вид

    private func ambience() -> (WorldAmbience, SKCameraNode) {
        let camera = SKCameraNode()
        camera.setScale(2)
        return (WorldAmbience(camera: camera, world: SKNode(), sceneSize: CGSize(width: 844, height: 390),
                              biome: GameContent.current.biomes.biomes[0].name, z: 980), camera)
    }

    func testLookComesGoesAndSurvivesMapChange() throws {
        let low = MetaStore.lowEndMode
        defer { MetaStore.lowEndMode = low }
        let dark = try condition(#"{"id": "n", "title": "N", "look": {"shade": {"color": [0, 0, 0.1], "alpha": 0.6, "light": 400}, "particles": {"kind": "fall", "color": [1, 1, 1], "rate": 50, "streak": true}}}"#)
        for reduced in [false, true] {
            MetaStore.lowEndMode = reduced
            let (air, camera) = ambience()
            func emitters() -> Int { camera.children.filter { $0 is SKEmitterNode }.count }
            let before = (camera.children.count, emitters())
            air.apply(field: [dark])
            XCTAssertNotNil(camera.childNode(withName: "shade"), "тьма — это обзор, её «Меньше эффектов» не убирает")
            XCTAssertEqual(emitters() - before.1, reduced ? 0 : 1)
            let count = camera.children.count
            air.apply(field: [dark])
            XCTAssertEqual(camera.children.count, count, "та же погода второй раз не ставится")
            air.apply(biome: GameContent.current.biomes.biomes.last!.name)
            XCTAssertNotNil(camera.childNode(withName: "shade"), "смена карты погоду не трогает")

            // Круг света идёт за героем, а не за камерой
            air.update(deltaTime: 0.1, cameraPosition: CGPoint(x: 100, y: 0), hero: CGPoint(x: 160, y: 40))
            XCTAssertEqual(camera.childNode(withName: "shade")?.position, CGPoint(x: 30, y: 20))
        }
    }

    /// Капля живёт доли секунды: прозрачность по ключам гасила весь дождь разом, он мигал. Медленный снег проявляется плавно
    func testFastRainDoesNotBlink() throws {
        let low = MetaStore.lowEndMode
        MetaStore.lowEndMode = false
        defer { MetaStore.lowEndMode = low }
        for (speed, smooth) in [(1700, false), (850, false), (170, true)] {
            let (air, camera) = ambience()
            let before = Set(camera.children)
            air.apply(field: [try condition(#"{"id": "n", "title": "N", "look": {"particles": {"kind": "fall", "color": [1, 1, 1], "rate": 50, "speed": \#(speed)}}}"#)])
            let rain = try XCTUnwrap(camera.children.first { !before.contains($0) && $0 is SKEmitterNode } as? SKEmitterNode)
            XCTAssertEqual(rain.particleAlphaSequence != nil, smooth, "скорость \(speed)")
            XCTAssertEqual(rain.particleLifetime < 1, !smooth, "скорость \(speed)")
            if !smooth { XCTAssertEqual(rain.particleAlpha, 0.75, accuracy: 0.01) }
        }
    }

    /// Окно закрывает экран целиком и не меньше обещанного круга света
    func testShadeCoversTheScreen() throws {
        for light in [80, 400, 1500] {
            let (air, camera) = ambience()
            air.apply(field: [try condition(#"{"id": "n", "title": "N", "look": {"shade": {"color": [0, 0, 0], "alpha": 0.9, "light": \#(light)}}}"#)])
            let shade = try XCTUnwrap(camera.childNode(withName: "shade") as? SKSpriteNode)
            XCTAssertGreaterThan(shade.size.width / 2, hypot(844, 390) / 2 + 60, "\(light)")
            XCTAssertGreaterThan(shade.size.width / 2, CGFloat(light) / 2, "\(light)")
        }
    }

    // MARK: Сцена (на пакете игры; без `world.json` проверять нечего)

    private var view: SKView!
    private var progress: ProgressionData!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        view.presentScene(nil)
        view = nil
        RunSaveStore.clear()
        ProgressionStore.data = progress
        super.tearDown()
    }

    private func start(wave: Int, daily: DailyChallenge? = nil, run: RunState = RunState()) -> GameScene {
        let scene = GameScene(size: view.bounds.size, startWave: wave, daily: daily, run: run)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        return scene
    }

    /// Волна, на которой действует фаза, что-то меняющая
    private func notableWave() throws -> Int {
        let cycle = GameContent.current.world?.dayCycle
        return try XCTUnwrap((1...60).first { WorldClock.phase(wave: $0, cycle: cycle)?.condition.isNotable == true })
    }

    func testSceneAppliesAndTellsAboutIt() throws {
        try XCTSkipIf(GameContent.current.world?.dayCycle?.phases.contains(where: \.isNotable) != true, "в пакете нет времени суток")
        let wave = try notableWave()
        let scene = start(wave: wave)
        let phase = try XCTUnwrap(WorldClock.phase(wave: wave, cycle: GameContent.current.world?.dayCycle))
        XCTAssertTrue(scene.field.contains { $0.condition.id == phase.condition.id })
        XCTAssertEqual(scene.player.field.hero.count, scene.field.filter { $0.condition.hero != nil }.count)
        let note = try XCTUnwrap(scene.runNotes.first { $0.title == L(phase.condition.title) })
        XCTAssertTrue(note.now)
        XCTAssertFalse(note.details.isEmpty)
        if phase.condition.icon != nil { XCTAssertTrue(scene.fieldIcons.contains { $0.name == phase.condition.icon }) }

        // Множитель монет ночи — через те же статы, что усиления (`CoinMath` держит общий потолок)
        if let coins = phase.condition.hero?.coinMult, coins != 1, scene.field.count == 1 {
            XCTAssertEqual(scene.player.stats.coinPerkMult, coins, accuracy: 0.001)
        }
        // Дошли до волны без условий — всё снова нейтрально
        scene.devField = []
        scene.updateField()
        XCTAssertTrue(scene.player.field.hero.isEmpty && scene.fieldNotes.isEmpty && scene.fieldIcons.isEmpty)
        XCTAssertEqual(scene.player.stats.coinPerkMult, 1, accuracy: 0.001)
    }

    func testNoWeatherInDailyAndSameAfterResume() throws {
        try XCTSkipIf(GameContent.current.world == nil, "в пакете нет world.json")
        XCTAssertTrue(start(wave: try notableWave(), daily: DailyChallenge.today).field.isEmpty, "цели задания дня считаются по обычной волне")
        let run = RunState()
        let wave = try XCTUnwrap((2...80).first { WorldClock.weather(wave: $0, map: Biome.forWave($0).name, seed: run.seed,
                                                                     rules: GameContent.current.world?.weather) != nil })
        let first = start(wave: wave, run: run)
        first.gainPerk(RunPerk.allCases[0], source: "wave")
        let again = start(wave: wave, run: RunState(save: first.snapshot()))
        XCTAssertEqual(again.field.map(\.condition.id), first.field.map(\.condition.id))
    }
}
