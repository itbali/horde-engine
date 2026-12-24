import SpriteKit
import XCTest
@testable import HordeEngine

/// Незаконченный забег (`RunSave`, `resumeRun`) и перевыбор усилений (`perkTools`)
final class RunSaveTests: XCTestCase {
    private var progress: ProgressionData!
    private var history: RunHistory.Stored!
    private var view: SKView!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        history = RunHistory.stored
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        RunSaveStore.clear()
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        view.presentScene(nil)
        view = nil
        RunSaveStore.clear()
        ProgressionStore.data = progress
        RunHistory.replace(with: history)
        super.tearDown()
    }

    private func start(wave: Int = 1, run: RunState = RunState()) -> GameScene {
        show(GameScene(size: view.bounds.size, startWave: wave, run: run))
    }

    @discardableResult
    private func show(_ scene: GameScene) -> GameScene {
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        return scene
    }

    private func skipIfOff() throws {
        try XCTSkipUnless(RunSaveStore.isEnabled, "пакет не включил resumeRun")
    }

    // MARK: Запись

    func testSaveIsRoundTripped() throws {
        let save = RunSave(pack: "p", date: Date(timeIntervalSince1970: 5), playerClass: "c", prestige: 1, weapons: ["w"], weaponIndex: 0,
                           wave: 7, hp: 40, maxHP: 100, perks: ["a", "a"], evolved: ["w": "x"],
                           curses: [.init(source: .init(event: "e", choice: 1, outcome: 0), wavesLeft: 2)], lastEvent: "e", announced: ["s"],
                           goal: .make(startWave: 3, using: &rng), goalProgress: 4, goalDone: false, firstWave: 3, countedForWeekly: true,
                           revived: false, pending: .init(perks: ["b"], source: "wave"), afterBoss: nil, tools: .init(uses: ["ban": 1], banned: ["z"], held: "a"),
                           kills: 10, coins: 20, bosses: 0, seconds: 30, segment: nil)
        XCTAssertEqual(try JSONDecoder().decode(RunSave.self, from: JSONEncoder().encode(save)), save)
    }

    private var rng = SystemRandomNumberGenerator()

    /// Первая волна без усилений — продолжать нечего; с усилением или со второй волны — есть
    func testFreshRunIsNotSaved() throws {
        try skipIfOff()
        let scene = start()
        XCTAssertNil(RunSaveStore.current())
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.saveRun()
        XCTAssertEqual(RunSaveStore.current()?.perks, [RunPerk.allCases[0].rawValue])
        XCTAssertEqual(RunSaveStore.current()?.wave, 1)
    }

    func testResumeRestoresRun() throws {
        try skipIfOff()
        let scene = start(wave: 2)
        scene.waves.debugHold = true
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.run.goalProgress = 3
        scene.run.tools.banned = [RunPerk.allCases[1].rawValue]
        scene.player.payHealth(scene.player.hp / 2)
        scene.kills = 12
        scene.runCoins = 34
        let hp = scene.player.hp
        scene.saveRun()

        // Как после убитого приложения: сцена не заканчивала забег
        let resumed = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)))
        XCTAssertEqual(resumed.startWave, 2)
        XCTAssertEqual(resumed.player.hp, hp, "закрыть игру — не лечение")
        XCTAssertEqual(resumed.run.perks, [RunPerk.allCases[0]])
        XCTAssertEqual(resumed.run.goal, scene.run.goal)
        XCTAssertEqual(resumed.run.goalProgress, 3)
        XCTAssertEqual(resumed.run.tools.banned, [RunPerk.allCases[1].rawValue])
        XCTAssertEqual(resumed.run.kills, 12, "незаписанный отрезок не потерян")
        XCTAssertEqual(RunHistory.runs.first?.kills, 12)
        XCTAssertEqual(ProgressionStore.data.totalKills, 12)
        XCTAssertEqual(resumed.run.firstWave, 2)
        XCTAssertEqual(RunSaveStore.current()?.segment?.kills, 0, "в новой записи — только новый отрезок")
    }

    func testDeathErasesSave() throws {
        try skipIfOff()
        let scene = start(wave: 2)
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.saveRun()
        XCTAssertNotNil(RunSaveStore.current())
        scene.player.payHealth(10_000)
        scene.gameOver()
        XCTAssertNil(RunSaveStore.current())
        scene.saveRun()
        XCTAssertNil(RunSaveStore.current(), "после гибели запись не возвращается")
    }

    /// Новый забег заканчивает прежний: он в истории, записи нет
    func testNewRunAbandonsOld() throws {
        try skipIfOff()
        let scene = start(wave: 2)
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.kills = 5
        scene.saveRun()
        let runs = RunHistory.records.runs
        _ = start(wave: 1)
        XCTAssertNil(RunSaveStore.current())
        XCTAssertEqual(RunHistory.records.runs, runs + 1)
        XCTAssertEqual(RunHistory.runs.first?.kills, 5)
    }

    /// Чужой класс, престиж, пакет или исчезнувшее оружие — запись не годится
    func testForeignSaveIsRejected() throws {
        try skipIfOff()
        let scene = start(wave: 3)
        let good = scene.snapshot()
        let data = ProgressionStore.data
        XCTAssertTrue(RunSaveStore.isValid(good, progress: data))
        for edit in [{ $0.pack = "other" }, { $0.prestige += 1 }, { $0.playerClass = "nobody" }, { $0.weapons = ["no_such_weapon"] },
                     { $0.version += 1 }, { $0.hp = 0 }] as [(inout RunSave) -> Void] {
            var bad = good
            edit(&bad)
            XCTAssertFalse(RunSaveStore.isValid(bad, progress: data))
        }
        RunSaveStore.write(good)
        ProgressionStore.resetAll()
        XCTAssertNil(RunSaveStore.current(), "новая игра — без старого забега")
    }

    func testDailyIsNotSaved() throws {
        try skipIfOff()
        let scene = show(GameScene(size: view.bounds.size, startWave: 5, daily: DailyChallenge.today))
        XCTAssertFalse(scene.savesRun)
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.saveRun()
        XCTAssertNil(RunSaveStore.current())
    }

    /// Показанные карточки ждут в записи: выход из игры их не перемешивает
    func testPendingChoiceSurvives() throws {
        try skipIfOff()
        let scene = start(wave: 2)
        scene.waves.debugHold = true
        scene.preparePerks(source: "wave")
        let offer = try XCTUnwrap(scene.run.pending)
        RunSaveStore.write(scene.snapshot())
        let resumed = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)))
        XCTAssertEqual(resumed.run.pending, offer)
        let window = try XCTUnwrap(resumed.overlay as? PerkChoiceOverlay)
        window.choose(0)
        XCTAssertEqual(resumed.run.perks.map(\.rawValue), [offer.perks[0]])
        XCTAssertNil(resumed.run.pending)
        XCTAssertNil(resumed.overlay)
        XCTAssertEqual(RunSaveStore.current()?.perks, [offer.perks[0]])
    }

    /// Босс побеждён, усиление взято, класс — нет: продолжение спрашивает класс, а не усиление ещё раз
    func testBossChainContinues() throws {
        try skipIfOff()
        let boss = GameRules.current.waves.bossEvery
        // Забег начат раньше: на волне босса он не новый, усиления за пропущенные волны (`catchUp`) ни при чём
        let run = RunState()
        run.firstWave = 1
        let scene = start(wave: boss, run: run)
        scene.waves.debugHold = true
        scene.run.afterBoss = boss
        scene.gainPerk(RunPerk.allCases[0], source: "boss")
        var save = scene.snapshot()
        save.wave = boss + 1
        RunSaveStore.write(save)
        let resumed = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)))
        XCTAssertTrue(resumed.overlay is ClassChoiceOverlay)
        XCTAssertEqual(resumed.waves.wave, boss + 1)

        ProgressionStore.data.classSelected = true
        RunSaveStore.write(save)
        let next = show(try XCTUnwrap(GameScene.resuming(size: view.bounds.size)))
        XCTAssertNil(next.overlay)
        XCTAssertNil(next.run.afterBoss)
        XCTAssertEqual(next.state, .playing)
    }

    func testCurseComesBackFromPack() throws {
        try skipIfOff()
        let events = GameContent.current.events?.events ?? []
        var found: CurseSource?
        for e in events { for (c, choice) in e.choices.enumerated() { for (o, outcome) in (choice.outcomes ?? []).enumerated() where outcome.curse != nil {
            found = CurseSource(event: e.id, choice: c, outcome: o)
        } } }
        guard let source = found else { throw XCTSkip("в пакете нет проклятий") }
        let scene = start(wave: 2)
        scene.run.curses = [try XCTUnwrap(RunState.ActiveCurse(source: source, wavesLeft: 1, events: events))]
        let back = RunState(save: scene.snapshot())
        XCTAssertEqual(back.curses.map(\.wavesLeft), [1])
        XCTAssertEqual(back.curses.first?.title, scene.run.curses.first?.title)
        XCTAssertNil(RunState.ActiveCurse(source: .init(event: "gone", choice: 0, outcome: 0), events: events))
    }

    // MARK: Перевыбор

    private func perk(_ id: String) throws -> RunPerk {
        RunPerk(def: try JSONDecoder().decode(PerkDef.self, from: Data(#"{"id": "\#(id)", "icon": "medal", "title": "\#(id)", "details": "d", "maxStacks": 3, "effect": {}}"#.utf8)))
    }

    func testRollRespectsBanHoldAndShown() throws {
        let pool = try ["a", "b", "c", "d", "e", "f"].map(perk)
        for _ in 0..<40 {
            let banned = RunPerk.roll(taken: [], loadout: nil, tools: .init(banned: ["a", "b"]), from: pool, using: &rng)
            XCTAssertEqual(banned.count, 3)
            XCTAssertTrue(Set(banned.map(\.rawValue)).isDisjoint(with: ["a", "b"]))
            let held = RunPerk.roll(taken: [], loadout: nil, tools: .init(held: "f"), from: pool, using: &rng)
            XCTAssertEqual(held[0].rawValue, "f")
            XCTAssertEqual(Set(held).count, 3)
            let other = RunPerk.roll(taken: [], loadout: nil, tools: .init(), avoiding: Array(pool[0..<3]), from: pool, using: &rng)
            XCTAssertEqual(Set(other), Set(pool[3...]))
            // Новых меньше трёх — добираем показанными, без повторов
            let few = RunPerk.roll(taken: [], loadout: nil, tools: .init(), avoiding: Array(pool[0..<4]), from: pool, using: &rng)
            XCTAssertEqual(Set(few).count, 3)
            XCTAssertTrue(Set(few).isSuperset(of: pool[4...]))
        }
    }

    func testToolCostAndLimits() throws {
        let rules = try JSONDecoder().decode(GameRules.PerkTools.self, from: Data(#"""
        {"reroll": {"perRun": 3, "free": 1, "cost": {"base": 40, "perWave": 10}, "growth": 2}, "ban": {"perRun": 1}}
        """#.utf8))
        var state = PerkToolState()
        XCTAssertEqual(rules.cost(.reroll, wave: 6, state: state), 0)
        state.uses["reroll"] = 1
        XCTAssertEqual(rules.cost(.reroll, wave: 6, state: state), 100)
        state.uses["reroll"] = 2
        XCTAssertEqual(rules.cost(.reroll, wave: 6, state: state), 200)
        XCTAssertEqual(rules.left(.reroll, state: state), 1)
        XCTAssertEqual(rules.left(.ban, state: state), 1)
        XCTAssertEqual(rules.cost(.ban, wave: 6, state: state), 0)
        XCTAssertEqual(rules.left(.hold, state: state), 0, "нет в правилах — нельзя")
    }

    func testToolsInScene() throws {
        guard let rules = GameRules.current.perkTools, rules.reroll != nil, rules.ban != nil, rules.hold != nil else { throw XCTSkip("пакет без perkTools") }
        ProgressionStore.data.coins = 100_000
        let scene = start(wave: 2)
        scene.waves.debugHold = true
        scene.showPerkChoice { scene.dismissOverlay() }
        let first = try XCTUnwrap(scene.run.pending?.perks)

        let gone = RunPerk(rawValue: first[0])!
        XCTAssertTrue(scene.usePerkTool(.ban, on: gone))
        XCTAssertFalse(scene.run.pending!.perks.contains(gone.rawValue))
        XCTAssertEqual(Set(scene.run.pending!.perks).count, 3)
        XCTAssertEqual(Array(scene.run.pending!.perks[1...]), Array(first[1...]), "остальные карточки на месте")

        let kept = RunPerk(rawValue: first[1])!
        XCTAssertTrue(scene.usePerkTool(.hold, on: kept))
        XCTAssertFalse(scene.usePerkTool(.hold, on: kept), "дважды одно не отложить")
        XCTAssertTrue(scene.usePerkTool(.reroll, on: nil))
        XCTAssertEqual(scene.run.pending!.perks[0], kept.rawValue, "отложенное не перемешивается")

        scene.preparePerks(source: "wave")
        XCTAssertEqual(scene.run.pending!.perks[0], kept.rawValue)
        XCTAssertNil(scene.run.tools.held, "отложенное показано один раз")

        ProgressionStore.data.coins = 0
        scene.run.tools.uses["ban"] = 1
        if rules.cost(.ban, wave: 2, state: scene.run.tools) > 0 {
            XCTAssertFalse(scene.usePerkTool(.ban, on: RunPerk(rawValue: scene.run.pending!.perks[1])))
        }
    }

    /// Выбор инструмента в окне: «убрать» ждёт карточку, повторное касание отменяет
    func testOverlayArmsTool() throws {
        let perks = Array(RunPerk.allCases.prefix(3))
        let window = PerkChoiceOverlay(sceneSize: CGSize(width: 844, height: 390), perks: perks, taken: [],
                                       tools: PerkTool.allCases.map { .init(tool: $0, left: 1, cost: 10, enabled: true) }, coins: 50)
        var used: [(PerkTool, RunPerk?)] = [], picked: [RunPerk] = []
        window.onTool = { used.append(($0, $1)) }
        window.onSelect = { picked.append($0) }
        let buttons = Dictionary(uniqueKeysWithValues: window.toolButtons.map { ($0.tool, $0.button) })
        buttons[.ban]?.onTap?()
        window.choose(1)
        XCTAssertEqual(used.map(\.0), [.ban])
        XCTAssertEqual(used.first?.1, perks[1])
        buttons[.ban]?.onTap?()
        window.choose(2)
        XCTAssertEqual(picked, [perks[2]])
        buttons[.reroll]?.onTap?()
        XCTAssertEqual(used.last?.0, .reroll)
    }
}
