import SpriteKit
import XCTest
@testable import HordeEngine

/// Усиления за пропущенные волны (`rules.json` → `perkChoice.catchUp`): сколько, кому, волна ждёт, закрыть игру —
/// ни повтора, ни потери. Правило — своё, а не пакета
final class CatchUpTests: XCTestCase {
    private typealias Rule = GameRules.PerkChoice.CatchUp
    private var progress: ProgressionData!
    private var history: RunHistory.Stored!
    private var language: Language?
    private var view: SKView!
    private let rule = Rule(everyWaves: 6, max: 3)

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        history = RunHistory.stored
        language = Localization.choice
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        RunSaveStore.clear()
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        #if DEBUG
        Bench.bot = nil
        #endif
        view.presentScene(nil)
        view = nil
        RunSaveStore.clear()
        ProgressionStore.data = progress
        RunHistory.replace(with: history)
        Localization.choice = language
        super.tearDown()
    }

    @discardableResult
    private func show(_ scene: GameScene, _ rule: Rule?) -> GameScene {
        scene.catchUpRule = rule
        scene.waves.debugHold = true
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        return scene
    }

    private func start(wave: Int, run: RunState = RunState()) -> GameScene {
        show(GameScene(size: view.bounds.size, startWave: wave, run: run), rule)
    }

    private func window(_ scene: GameScene, file: StaticString = #filePath, line: UInt = #line) throws -> PerkChoiceOverlay {
        try XCTUnwrap(scene.overlay as? PerkChoiceOverlay, file: file, line: line)
    }

    private func texts(_ node: SKNode) -> [String] { node.children.compactMap { ($0 as? SKLabelNode)?.text } }

    // MARK: Правило

    func testCount() {
        let rule = Rule(everyWaves: 6, max: 6)
        XCTAssertEqual([1, 6, 7, 12, 13, 36, 37, 50, 500].map(rule.count), [0, 0, 1, 1, 2, 5, 6, 6, 6])
        XCTAssertEqual([1, 2, 3].map(Rule(everyWaves: 1, max: 9).count), [0, 1, 2])
    }

    func testFieldIsOptionalAndChecked() throws {
        func pack(_ json: String?) throws -> GameContent {
            try GameContent { name in
                guard name == "rules", let raw = AssetStore.packData("rules"),
                      var rules = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return AssetStore.packData(name) }
                var choice: [String: Any] = ["first": 2, "every": 3]
                choice["catchUp"] = json.map { try! JSONSerialization.jsonObject(with: Data($0.utf8)) }
                rules["perkChoice"] = choice
                return try? JSONSerialization.data(withJSONObject: rules)
            }
        }
        XCTAssertNil(try pack(nil).rules.perkChoice?.catchUp)
        XCTAssertEqual(try pack(#"{"everyWaves": 6, "max": 6}"#).rules.perkChoice?.catchUp?.count(startWave: 50), 6)
        for bad in [#"{"everyWaves": 0, "max": 6}"#, #"{"everyWaves": 6, "max": 0}"#, #"{"everyWaves": 6}"#] {
            XCTAssertThrowsError(try pack(bad), bad)
        }
    }

    // MARK: Окна

    func testWaveWaitsForAllChoices() throws {
        Localization.choice = .en
        let scene = start(wave: 13)
        for number in 1...2 {
            let window = try window(scene)
            XCTAssertEqual(scene.state, .overlay, "волна стоит")
            XCTAssertTrue(texts(window).contains { $0.hasPrefix("Boost \(number) of 2") }, "\(texts(window))")
            XCTAssertEqual(scene.run.perks.count, number - 1)
            window.choose(0)
        }
        XCTAssertNil(scene.overlay)
        XCTAssertEqual(scene.state, .playing)
        XCTAssertEqual(scene.run.perks.count, 2)
        XCTAssertNil(scene.run.catchUp)
        XCTAssertEqual(scene.waves.wave, 13)
    }

    /// Инструмент окна (перемешать) выбором не считается
    func testToolDoesNotSpendChoice() throws {
        guard GameRules.current.perkTools?.reroll != nil else { throw XCTSkip("в пакете нет «перемешать»") }
        ProgressionStore.data.coins = 1_000_000
        let scene = start(wave: 13)
        try window(scene).onTool?(.reroll, nil)
        XCTAssertEqual(scene.run.catchUp, CatchUp(taken: 0, total: 2))
        XCTAssertNotNil(scene.overlay as? PerkChoiceOverlay)
        XCTAssertTrue(scene.run.perks.isEmpty)
    }

    func testOnlyNewOrdinaryRun() {
        XCTAssertNil(start(wave: 6).overlay, "пропущено меньше шести волн")
        XCTAssertNil(show(GameScene(size: view.bounds.size, startWave: 50), nil).overlay, "нет поля — как раньше")
        XCTAssertNil(show(GameScene(size: view.bounds.size, startWave: 50, daily: DailyChallenge.today), rule).overlay, "задание дня")
        if let week = GameRules.current.weeklyRun.map({ WeeklyRun.forWeek("2026-W52", rules: $0) }) {
            XCTAssertNil(show(GameScene(size: view.bounds.size, weekly: week), Rule(everyWaves: 1, max: 9)).overlay as? PerkChoiceOverlay, "забег недели")
        }
        // Новая сцена того же забега: переход после босса, выбор класса
        let run = RunState()
        run.firstWave = 1
        XCTAssertNil(start(wave: 21, run: run).overlay)
        #if DEBUG
        let inventory = InventoryStore.data
        Sandbox.enter()
        defer { Sandbox.exit(); Sandbox.resetSetup(); InventoryStore.data = inventory }
        XCTAssertNil(start(wave: 50).overlay as? PerkChoiceOverlay, "полигон")
        #endif
    }

    // MARK: Закрыть игру посреди выбора

    func testClosingGameNeitherRepeatsNorLosesChoice() throws {
        try XCTSkipUnless(RunSaveStore.isEnabled, "пакет не включил resumeRun")
        let runs = RunHistory.records.runs
        var scene = start(wave: 50)
        for taken in 0..<3 {
            // Приложение убито под окном: в записи — те же карточки и сколько уже взято
            let offer = try XCTUnwrap(scene.run.pending), perks = scene.run.perks
            XCTAssertEqual(RunSaveStore.current()?.pending, offer)
            XCTAssertEqual(RunSaveStore.current()?.catchUp, CatchUp(taken: taken, total: 3))
            scene = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)), rule)
            XCTAssertEqual(scene.run.pending, offer, "карточки те же")
            XCTAssertEqual(scene.run.perks, perks)
            try window(scene).choose(0)
            XCTAssertEqual(scene.run.perks.map(\.rawValue), perks.map(\.rawValue) + [offer.perks[0]])
        }
        XCTAssertNil(scene.overlay, "всего три, а не заново")
        XCTAssertNil(RunSaveStore.current()?.catchUp)
        scene = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)), rule)
        XCTAssertNil(scene.overlay, "продолжение после выбора — без новых усилений")
        XCTAssertEqual(scene.run.perks.count, 3)
        XCTAssertEqual(RunHistory.records.runs, runs, "забег без единого убитого в историю не попал")
    }

    /// Карточки зависят от зерна и номера выбора, а не от того, закрывали ли игру: у продолженного забега они те же, что без выхода
    func testCardsFollowSeed() throws {
        try XCTSkipUnless(RunSaveStore.isEnabled, "пакет не включил resumeRun")
        func offers(closing: Bool) throws -> [[String]] {
            let run = RunState()
            run.seed = 77
            var scene = start(wave: 50, run: run), out: [[String]] = []
            while let window = scene.overlay as? PerkChoiceOverlay {
                out.append(try XCTUnwrap(scene.run.pending).perks)
                window.choose(0)
                if closing { scene = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)), rule) }
            }
            return out
        }
        let straight = try offers(closing: false)
        XCTAssertEqual(straight.count, 3)
        XCTAssertEqual(Set(straight).count, 3, "каждый раз — другие карточки")
        XCTAssertEqual(try offers(closing: true), straight)
    }

    /// Запись версии без поля читается
    func testOldSaveIsReadable() throws {
        let scene = start(wave: 2)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(scene.snapshot())) as? [String: Any])
        json["catchUp"] = nil
        XCTAssertNil(try JSONDecoder().decode(RunSave.self, from: JSONSerialization.data(withJSONObject: json)).catchUp)
    }

    #if DEBUG
    func testBenchBotTakesItsShare() {
        for (style, count) in [(BenchBot.Style.none, 0), (.first, 3)] {
            Bench.bot = BenchBot(style: style, seed: 1)
            let scene = start(wave: 50)
            XCTAssertEqual(scene.run.perks.count + scene.run.evolved.count, count, style.rawValue)
            XCTAssertNil(scene.run.catchUp)
            XCTAssertNil(scene.overlay)
            XCTAssertEqual(scene.state, .playing)
        }
    }
    #endif

    // MARK: Вид

    /// «Усиление 1 из 6» помещается на всех языках и экранах
    func testStepFitsTheScreen() {
        let perks = Array(RunPerk.allCases.prefix(3))
        for language in Language.allCases {
            Localization.choice = language
            for screen in [CGSize(width: 956, height: 440), CGSize(width: 667, height: 375), CGSize(width: 744, height: 1133), CGSize(width: 1210, height: 834)] {
                let plain = PerkChoiceOverlay(sceneSize: screen, perks: perks, taken: [])
                let window = PerkChoiceOverlay(sceneSize: screen, perks: perks, taken: [], step: (6, 6))
                let new = window.children.compactMap { $0 as? SKLabelNode }.filter { !texts(plain).contains($0.text ?? "") }
                XCTAssertEqual(new.count, 1, "\(language) \(screen)")
                for label in new {
                    XCTAssertTrue(label.text?.contains("6") == true)
                    XCTAssertLessThan(label.calculateAccumulatedFrame().width, window.sceneSize.width - 40, "\(language) \(screen)")
                    XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 10)
                }
                XCTAssertEqual(texts(PerkChoiceOverlay(sceneSize: screen, perks: perks, taken: [], step: (1, 1))), texts(plain), "один выбор — без счёта")
            }
        }
    }
}
