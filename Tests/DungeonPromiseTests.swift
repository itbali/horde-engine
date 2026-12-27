import SpriteKit
import XCTest
@testable import HordeEngine

/// Подземелье говорит правду до спуска: сколько этажей, что дадут за каждый и что ниже дна. Числа — из пакета: обещанное
/// сверяется с выданным на каждом этаже каждой его мини-карты; у игры без мини-карт сцены пропускаются
class DungeonPromiseTests: XCTestCase {
    private var view: SKView!
    private var progress: ProgressionData!
    private var bag: InventoryData!
    private var language: Language?

    override func setUp() {
        super.setUp()
        (progress, bag, language) = (ProgressionStore.data, InventoryStore.data, Localization.choice)
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        InventoryStore.reset()
    }

    override func tearDown() {
        view?.presentScene(nil)
        view = nil
        Siege.clear()
        RunSaveStore.clear()
        (ProgressionStore.data, InventoryStore.data, Localization.choice) = (progress, bag, language)
        super.tearDown()
    }

    // MARK: Помощники

    private func dungeons() throws -> [DungeonDef] {
        guard let all = GameContent.current.encounters?.dungeons, !all.isEmpty else { throw XCTSkip("в пакете нет мини-карт") }
        return all
    }

    private func start(size: CGSize = CGSize(width: 844, height: 390), weekly: WeeklyRun? = nil) -> GameScene {
        view?.presentScene(nil)
        view = SKView(frame: CGRect(origin: .zero, size: size))
        let scene = weekly.map { GameScene(size: size, weekly: $0) } ?? GameScene(size: size, startWave: 3)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        scene.godMode = true
        scene.worldNode.removeAllActions()
        scene.waves.debugHold = true
        return scene
    }

    private func portal(_ def: DungeonDef) throws -> EncounterDef {
        try XCTUnwrap(GameContent.current.encounters?.kinds.first { $0.dungeon == def.id }, "в \(def.id) нет хода")
    }

    private func enter(_ scene: GameScene, _ def: DungeonDef) throws -> Dungeon {
        scene.devEnter(try portal(def))
        return try XCTUnwrap(scene.dungeon)
    }

    /// Этаж зачищен: все вышли и все легли
    private func clear(_ scene: GameScene, _ d: Dungeon) {
        (scene.enemies + scene.bosses as [SKNode]).forEach { $0.removeFromParent() }
        (scene.enemies, scene.bosses) = ([], [])
        (d.spawned, d.bossOut) = (d.plan.enemies, true)
        scene.updateDungeon(0.01)
        XCTAssertTrue(d.isCleared)
    }

    private func reward(_ json: String) throws -> RunEventDef.Reward {
        try JSONDecoder().decode(RunEventDef.Reward.self, from: Data(json.utf8))
    }

    private func sign(_ node: EncounterNode?) -> [String] { node?.sign?.lines.map(\.text) ?? [] }

    private func texts(_ node: SKNode) -> [String] { node.children.flatMap { [($0 as? SKLabelNode)?.text].compactMap { $0 } + texts($0) } }

    /// Этажи для проверки: все и ещё два ниже дна, если туда пускают
    private func floors(_ def: DungeonDef) -> ClosedRange<Int> { 1...(def.floors.count + (def.deeper == nil ? 0 : 2)) }

    // MARK: Который этаж

    /// «N из M» — только там, где это правда: у одного этажа и ниже дна знаменателя нет
    func testFloorNumbers() throws {
        Localization.choice = .en
        func def(_ floors: Int, deeper: Bool) throws -> DungeonDef {
            let list = Array(repeating: #"{"enemies": 3}"#, count: floors).joined(separator: ",")
            return try JSONDecoder().decode(DungeonDef.self, from: Data(#"{"id": "d", "map": "m", "exit": "e", "down": "s", \#(deeper ? #""deeper": {"levels": 2},"# : "") "floors": [\#(list)]}"#.utf8))
        }
        let deep = try def(3, deeper: true), flat = try def(3, deeper: false), single = try def(1, deeper: false), well = try def(1, deeper: true)
        XCTAssertEqual((1...5).map(deep.floorTitle), ["Floor 1/3", "Floor 2/3", "Floor 3/3", "Floor 4", "Floor 5"])
        XCTAssertEqual((1...4).map(deep.floorBanner), ["Floor 1 of 3", "Floor 2 of 3", "Floor 3 of 3", "Floor 4"])
        XCTAssertEqual(flat.floorTitle(3), "Floor 3/3")
        XCTAssertEqual([single.floorTitle(1), single.floorBanner(1), well.floorTitle(1), well.floorTitle(2)], ["Floor 1", "Floor 1", "Floor 1", "Floor 2"])
        for def in GameContent.current.encounters?.dungeons ?? [] {
            for n in floors(def) {
                let isCounted = def.floors.count > 1 && n <= def.floors.count
                XCTAssertEqual(def.floorTitle(n), isCounted ? "Floor \(n)/\(def.floors.count)" : "Floor \(n)", def.id)
            }
        }
    }

    // MARK: Обещано = выдано

    /// Что награда дала на самом деле — теми же словами, какими её обещали
    private func outcome(_ scene: GameScene, _ reward: RunEventDef.Reward, _ place: String) -> Set<String> {
        InventoryStore.reset()
        let coins = scene.runCoins, perks = scene.run.perks.count, counts = scene.hero.activeSkillCounts
        var rng = RunSeed.generator(7, place)
        let lines = scene.grant(reward, source: "dungeon", using: &rng).map(\.text)
        var got = Set<String>()
        if scene.runCoins > coins { got.insert(L("+%d coins", scene.runCoins - coins)) }
        got.formUnion(InventoryStore.data.backpack.map(\.rarity.promise))
        if scene.run.perks.count > perks, let perk = scene.run.perks.last {
            got.insert(PerkRarity(rawValue: reward.perk ?? "") == nil ? perk.title : perk.rarity.promise)
        }
        if let heal = reward.heal {
            let amount = heal <= 1 ? Int((Double(scene.player.maxHP) * heal).rounded()) : Int(heal)
            XCTAssertTrue(lines.contains(L("+%d health", amount)), "\(place): \(lines)")
            got.insert(heal <= 1 ? L("+%d%% health", Int((heal * 100).rounded())) : L("+%d health", amount))
        }
        for (id, count) in scene.hero.activeSkillCounts where count > counts[id] ?? 0 {
            got.insert("\(SkillDef.named(id).map { L($0.name) } ?? id) ×\(count - (counts[id] ?? 0))")
        }
        return got
    }

    private func said(_ promise: String?) -> Set<String> { Set((promise ?? "").components(separatedBy: ", ")) }

    /// Каждый этаж каждой мини-карты пакета, включая этажи ниже дна; монеты — с жадностью, престижем и усилением на монеты
    func testPromiseIsWhatIsGiven() throws {
        let all = try dungeons()
        ProgressionStore.data.prestige = 2
        ProgressionStore.data.upgradeLevels["greed"] = 3
        let scene = start()
        if let rich = RunPerk.allCases.first(where: { $0.def.effect.coinMult > 1 }) { scene.gainPerk(rich, source: "test") }
        XCTAssertGreaterThan(scene.credit(for: 1000), 1000, "множитель монет не единица — иначе проверка пройдёт и с голым числом")
        for def in all {
            for n in floors(def) {
                let place = "\(def.id), этаж \(n)", floor = try XCTUnwrap(def.floor(n))
                guard let reward = floor.reward else { XCTAssertNil(scene.promise(floor.reward)); continue }
                let promise = try XCTUnwrap(scene.promise(reward), place)
                XCTAssertEqual(said(promise), outcome(scene, reward, place), place)
            }
        }
    }

    /// Все виды наград и углы: редкость кончилась, усиление уже взято до предела, брать нечего, рюкзак
    func testEveryKindOfReward() throws {
        let scene = start()
        XCTAssertNil(scene.promise(nil))
        for json in [#"{"coins": 80}"#, #"{"heal": 0.25}"#, #"{"heal": 40}"#, #"{"item": "rare", "coins": 150}"#, #"{"item": "legendary", "heal": 0.3}"#,
                     #"{"perk": "common", "heal": 0.2}"#, #"{"perk": "rare"}"#] {
            let r = try reward(json)
            if let id = r.perk, !RunPerk.allCases.contains(where: { $0.rarity.rawValue == id }) { continue }
            XCTAssertEqual(said(scene.promise(r)), outcome(scene, r, json), json)
        }
        if let skill = GameContent.current.skills.first(where: { AbilityType(rawValue: $0.id) != nil }) {
            let r = try reward(#"{"ability": {"id": "\#(skill.id)", "count": 2}}"#)
            XCTAssertEqual(said(scene.promise(r)), outcome(scene, r, "навык"))
        }
        let buff = try XCTUnwrap(PlayerBuff.allCases.first)
        XCTAssertEqual(scene.promise(try reward(#"{"buff": "\#(buff.rawValue)"}"#)), buff.shortTitle)

        // Названное усиление — по имени; взято до предела — выпадет любое, и обещаем любое
        let named = try XCTUnwrap(RunPerk.eligible(taken: scene.run.perks, loadout: scene.weaponLoadout).first)
        let byName = try reward(#"{"perk": "\#(named.rawValue)"}"#)
        XCTAssertEqual(scene.promise(byName), named.title)
        while scene.run.perks.filter({ $0 == named }).count < named.maxStacks { scene.run.perks.append(named) }
        XCTAssertEqual(scene.promise(byName), L("a boost for the run"))
        // Редких больше нет — не врать про редкое
        for perk in RunPerk.allCases where perk.rarity == .rare { scene.run.perks += Array(repeating: perk, count: perk.maxStacks) }
        XCTAssertNotEqual(scene.promise(try reward(#"{"perk": "rare"}"#)), L("a rare boost for the run"))
        // Взято всё — нечего и обещать
        scene.run.perks = RunPerk.allCases.flatMap { Array(repeating: $0, count: $0.maxStacks) }
        XCTAssertNil(scene.promise(try reward(#"{"perk": "common"}"#)))
        XCTAssertEqual(scene.promise(try reward(#"{"perk": "common", "coins": 10}"#)), L("+%d coins", scene.credit(for: 10)))
    }

    /// Забег недели: вместо вещи — монеты, и обещаны монеты
    func testWeeklyRunPromisesCoinsForItems() throws {
        let rules = try JSONDecoder().decode(GameRules.WeeklyRun.self, from: Data(#"{"startWave": 3, "upgrades": {}, "skills": [], "classSkills": 1, "revive": false, "rewards": [{"wave": 3, "coins": 100}]}"#.utf8))
        let scene = start(weekly: .forWeek("2026-W52", rules: rules))
        let r = try reward(#"{"item": "legendary"}"#), coins = scene.runCoins
        XCTAssertEqual(scene.promise(r), L("coins for an item"))
        var rng = RunSeed.generator(1, "week")
        _ = scene.grant(r, source: "dungeon", using: &rng)
        XCTAssertGreaterThan(scene.runCoins, coins)
        XCTAssertTrue(InventoryStore.data.backpack.isEmpty)
    }

    // MARK: Что видит игрок

    /// Вход: сколько этажей и что на дне — ещё на поверхности; у тайника — только когда преграда разбита
    func testEntranceTellsWhatIsBelow() throws {
        for def in try dungeons() {
            let scene = start(), kind = try portal(def)
            scene.startEncounter(kind)
            let e = try XCTUnwrap(scene.encounter)
            if kind.hidden != nil {
                scene.updateEncounter(0.01)
                XCTAssertNil(e.node)
                XCTAssertTrue(scene.encounterNotes.isEmpty)
                e.cover?.receiveDamage(1_000_000, isCrit: false)
            }
            scene.player.position = CGPoint(x: 5000, y: 5000)
            scene.updateEncounter(0.01)
            let lines = sign(e.node)
            XCTAssertEqual(lines.first, def.floors.count > 1 ? L("Floors: %d", def.floors.count) : L("One floor"), def.id)
            let prize = scene.promise(def.floors.last?.reward)
            XCTAssertEqual(lines.dropFirst().first, prize.map { L("At the bottom: %@", $0) }, def.id)
            XCTAssertTrue(try XCTUnwrap(scene.encounterNotes.first).details.contains(lines[0]), "то же — во вкладке «Герой и баффы»")
        }
    }

    /// Весь путь: плашка, баннер, за что бой, подписи ходов; ниже дна — честно
    func testFloorsTellTheirRewardAndWhatIsNext() throws {
        for def in try dungeons() {
            let scene = start(), title = L(try portal(def).title), d = try enter(scene, def)
            for n in floors(def) {
                let place = "\(def.id), этаж \(n)"
                if n > 1 { scene.descend(to: n) }
                scene.refreshHUD()
                let hud = texts(scene.hud)
                XCTAssertTrue(hud.contains(def.floorTitle(n)), "\(place): \(hud)")
                XCTAssertTrue(hud.contains(def.floorBanner(n)), place)
                let prize = scene.promise(def.floor(n)?.reward)
                XCTAssertEqual(scene.taskLine?.text, prize.map { L("Floor reward: %@", $0) } ?? title, place)
                XCTAssertTrue(try XCTUnwrap(scene.encounterNotes.first).badge == def.floorTitle(n), place)

                clear(scene, d)
                XCTAssertEqual(scene.taskLine?.text, title, "\(place): награда выдана, больше не обещаем")
                XCTAssertEqual(sign(d.exits.first?.node), [L("LEAVE"), L("The wave will go on")], place)
                guard let next = def.plan(n + 1) else { XCTAssertEqual(d.exits.count, 1, place); continue }
                let down = sign(d.exits.last?.node), look = try XCTUnwrap(def.floor(n + 1))
                XCTAssertEqual(d.exits.map(\.deeper), [false, true])
                XCTAssertEqual(down.first, L("DEEPER"))
                if n >= def.floors.count, look.reward != nil {
                    XCTAssertEqual(down[1], L("Bottom passed: enemies get stronger, same reward"), place)
                    XCTAssertGreaterThan(next.levels, try XCTUnwrap(def.plan(n)).levels, "и правда сильнее")
                } else {
                    XCTAssertEqual(down[1], ([def.floorTitle(n + 1)] + [scene.promise(look.reward)].compactMap { $0 }).joined(separator: ": "), place)
                }
                XCTAssertEqual(down.dropFirst(2).first, next.boss.flatMap(BossType.init(rawValue:)).map { L("MINI-BOSS: %@", $0.title) }, place)
            }
        }
    }

    /// Взял усиление на монеты посреди этажа — обещание подросло вместе с выдачей
    func testPromiseFollowsTheHero() throws {
        guard let rich = RunPerk.allCases.first(where: { $0.def.effect.coinMult > 1 }) else { throw XCTSkip("в пакете нет усиления на монеты") }
        guard let def = try dungeons().first(where: { ($0.floors[0].reward?.coins ?? 0) >= 20 }) else { throw XCTSkip("нет этажа с монетами") }
        let scene = start(), d = try enter(scene, def)
        let before = try XCTUnwrap(d.reward)
        scene.gainPerk(rich, source: "test")
        scene.updateDungeon(0.3)
        XCTAssertNotEqual(d.reward, before)
        XCTAssertEqual(d.reward, scene.promise(def.floors[0].reward))
    }

    // MARK: Экран

    private static let sizes = [CGSize(width: 390, height: 844), CGSize(width: 667, height: 375), CGSize(width: 956, height: 440),
                                CGSize(width: 744, height: 1133), CGSize(width: 1032, height: 1376)]

    private func frame(_ node: EncounterNode) throws -> CGRect {
        try XCTUnwrap(node.sign).calculateAccumulatedFrame().offsetBy(dx: node.position.x, dy: node.position.y)
    }

    /// Подпись хода читается и помещается: `hero` — где герой, на него смотрит камера
    private func assertReadable(_ scene: GameScene, _ node: EncounterNode, _ place: String) throws {
        let sign = try XCTUnwrap(node.sign), zoom = scene.cameraZoom
        XCTAssertGreaterThan(node.zPosition + sign.zPosition, GameConfig.Z.hud - 20, "\(place): под темнотой")
        XCTAssertLessThan(node.zPosition + sign.zPosition, GameConfig.Z.hud, "\(place): поверх кнопок")
        for label in sign.children.compactMap({ $0 as? SKLabelNode }) {
            XCTAssertGreaterThanOrEqual(label.fontSize / zoom, 9, "\(place) «\(label.text ?? "")»")
            XCTAssertEqual((label.children.first as? SKLabelNode)?.text, label.text, "\(place): тень")
        }
        // Герой в круге хода и на подходе снизу, когда ход только показался из-под плашки волны
        let half = CGSize(width: scene.size.width * zoom / 2, height: scene.size.height * zoom / 2)
        for (dx, dy) in [(-80, 0), (80, 0), (0, -80), (0, 80), (0, 0), (0, 63 * zoom - half.height), (0, -half.height * 0.6)] as [(CGFloat, CGFloat)] {
            let hero = CGPoint(x: node.position.x + dx, y: node.position.y + dy), spot = "\(place), герой \(dx),\(dy) от хода"
            scene.cameraNode.position = hero
            scene.settleSign(node)
            let box = try frame(node)
            let screen = CGRect(x: hero.x - half.width, y: hero.y - half.height, width: 2 * half.width, height: 2 * half.height)
            XCTAssertTrue(screen.contains(box), "\(spot): за краем экрана")
            // Плашка волны — 63 pt сверху; на герое подпись не лежит, если он сам не вошёл в неё сбоку или сверху
            if dy < -80 {
                // На зачищенном этаже наверху только плашка и значки состояний: подпись ниже и их
                XCTAssertLessThan(box.maxY, screen.maxY - (scene.dungeon == nil ? 63 : scene.hud.topDepth) * zoom, "\(spot): под плашкой волны")
                XCTAssertGreaterThan(box.minY, hero.y + 60, "\(spot): на герое")
            }
        }
        scene.cameraNode.position = CGPoint(x: node.position.x, y: node.position.y)
        scene.settleSign(node)
    }

    /// 5 языков, телефон и iPad: подписи входа и ходов, строка задачи и плашка этажа
    func testEverythingFits() throws {
        let all = try dungeons()
        for size in Self.sizes {
            let scene = start(size: size)
            // Телефон движка — только горизонтальный: на узком вертикальном проверяются подписи, не HUD
            let hasHUD = size.width >= 667
            for lang in Language.allCases {
                Localization.choice = lang
                for def in all {
                    scene.startEncounter(try portal(def))
                    if let cover = scene.encounter?.cover { cover.receiveDamage(1_000_000, isCrit: false) }
                    scene.updateEncounter(0.01)
                    try assertReadable(scene, try XCTUnwrap(scene.encounter?.node), "\(lang) \(size) вход \(def.id)")
                    let d = try enter(scene, def)
                    for n in 1...(def.floors.count + (def.deeper == nil ? 0 : 1)) {
                        let place = "\(lang) \(size) \(def.id), этаж \(n)"
                        if n > 1 { scene.descend(to: n) }
                        if hasHUD { try assertTaskFits(scene, place) }
                        scene.player.position = CGPoint(x: d.arena.midX, y: d.arena.midY - 200)
                        clear(scene, d)
                        scene.refreshHUD()
                        XCTAssertLessThan(scene.hud.topDepth, 90, "\(place): строки задачи и цели уступили место подписям")
                        for exit in d.exits { try assertReadable(scene, exit.node, place) }
                        assertApart(d, try d.exits.map { try frame($0.node) }, place)
                    }
                    scene.leaveDungeon(quiet: true)
                }
            }
        }
    }

    private func assertTaskFits(_ scene: GameScene, _ place: String) throws {
        scene.refreshHUD()
        let hud = scene.hud!, text = try XCTUnwrap(scene.taskLine?.text)
        let row = try XCTUnwrap(hud.children.first { node in
            node.children.contains { ($0 as? SKLabelNode)?.text?.replacingOccurrences(of: "\n", with: " ") == text }
        }, place)
        let label = try XCTUnwrap(row.children.compactMap { $0 as? SKLabelNode }.first)
        XCTAssertGreaterThanOrEqual(label.fontSize, 9, place)
        let backpack = try XCTUnwrap(hud.children.compactMap { $0 as? GameButton }.map(\.frame.minX).min())
        let box = row.calculateAccumulatedFrame()
        XCTAssertLessThan(box.maxX, backpack, "\(place): лезет под рюкзак")
        for other in hud.children where other !== row && !other.isHidden && (other is SKSpriteNode || other is SKLabelNode) && other.name != "banner" {
            XCTAssertFalse(box.insetBy(dx: 0, dy: 1).intersects(other.calculateAccumulatedFrame()), "\(place): строка задачи на другой надписи")
        }
        let plate = try XCTUnwrap(hud.children.compactMap { $0 as? SKLabelNode }.first { $0.text == scene.dungeon.map { $0.def.floorTitle($0.floor) } }, place)
        XCTAssertLessThanOrEqual(plate.frame.width, 122, "\(place): шире плашки")
    }

    /// Длинная награда не мельчает до нечитаемой, а встаёт второй строкой и сдвигает то, что ниже; короткая возвращает как было
    func testLongRewardTakesTheSecondRow() throws {
        let scene = start(size: CGSize(width: 667, height: 375)), hud = scene.hud!
        let long = try reward(#"{"item": "legendary", "coins": 1500, "heal": 0.3}"#)
        func rows() throws -> (task: CGRect, goal: CGRect, label: SKLabelNode) {
            let lines = hud.children.filter { !$0.isHidden && !($0 is SKLabelNode) }
            func row(_ mark: String) throws -> SKNode { try XCTUnwrap(lines.first { texts($0).contains { $0.contains(mark) } }, mark) }
            let task = try row("%"), goal = try row("ЦЕЛЬ")
            return (task.calculateAccumulatedFrame(), goal.calculateAccumulatedFrame(), try XCTUnwrap(task.children.compactMap { $0 as? SKLabelNode }.first))
        }
        for lang in Language.allCases {
            Localization.choice = lang
            hud.setGoal("ЦЕЛЬ", done: false)
            hud.setTask("10%")
            let short = try rows()
            hud.setTask(L("Floor reward: %@", try XCTUnwrap(scene.promise(long))))
            let now = try rows()
            XCTAssertGreaterThanOrEqual(now.label.fontSize, 9, "\(lang)")
            XCTAssertEqual((now.label.children.first as? SKLabelNode)?.text, now.label.text, "\(lang): тень")
            XCTAssertLessThan(now.task.maxX, try XCTUnwrap(hud.children.compactMap { $0 as? GameButton }.map(\.frame.minX).min()), "\(lang)")
            XCTAssertFalse(now.task.insetBy(dx: 0, dy: 1).intersects(now.goal), "\(lang): на строке цели")
            XCTAssertEqual(now.task.maxY, short.task.maxY, accuracy: 6, "\(lang): верх на месте — не под плашкой")
            hud.setTask("10%")
            XCTAssertEqual(try rows().goal, short.goal, "\(lang): как было")
        }
    }

    /// Подписи двух ходов не налезают ни друг на друга, ни на чужой ход
    private func assertApart(_ d: Dungeon, _ signs: [CGRect], _ place: String) {
        guard signs.count == 2 else { return }
        XCTAssertFalse(signs[0].intersects(signs[1]), "\(place): подписи налезли")
        for (sign, other) in [(signs[0], d.exits[1].node), (signs[1], d.exits[0].node)] {
            let sprite = CGRect(x: other.position.x - other.sprite.size.width / 2, y: other.position.y - 55, width: other.sprite.size.width, height: 110)
            XCTAssertFalse(sign.intersects(sprite), "\(place): подпись на другом ходе")
        }
    }

    /// Где бы герой ни закончил бой и как бы ни легли камни, ходы встают так, что подписи обеих видны порознь
    func testExitsLeaveRoomForSigns() throws {
        guard let def = try dungeons().filter({ $0.floors.count > 1 }).min(by: { $0.area.width * $0.area.height < $1.area.width * $1.area.height }) else {
            throw XCTSkip("все мини-карты в один этаж")
        }
        for size in Self.sizes {
            let scene = start(size: size), d = try enter(scene, def)
            for wave in 0..<4 {
                scene.run.seed = UInt64(wave + 1)
                scene.descend(to: 1)
                for (x, y) in [(0, 0), (-220, 0), (220, 0), (-300, 200), (300, -200), (0, 300)] as [(CGFloat, CGFloat)] {
                    d.exits.forEach { $0.node.removeFromParent() }
                    (d.exits, d.isCleared) = ([], false)
                    scene.player.position = CGPoint(x: d.arena.midX + x, y: d.arena.midY + y)
                    clear(scene, d)
                    XCTAssertEqual(d.exits.count, 2)
                    assertApart(d, try d.exits.map { try frame($0.node) }, "\(size) камни \(wave), герой \(x),\(y)")
                }
            }
            // Обычные места: где бы между ходами ни был герой, подписи не под миникартой, не под рюкзаком и не на ячейках стволов
            guard size.width >= 667 else { continue }
            scene.hud.installWeaponSlots(Array(WeaponType.allCases.prefix(3)))
            let blocks = scene.hud.children.filter { $0 is GameButton || $0 is MinimapNode || ($0 as? SKShapeNode)?.childNode(withName: "icon") != nil }
                .map { $0 is MinimapNode ? CGRect(x: $0.position.x - 37, y: $0.position.y - 37, width: 74, height: 74) : $0.calculateAccumulatedFrame() }
            XCTAssertGreaterThanOrEqual(blocks.count, 5)
            for lang in Language.allCases {
                Localization.choice = lang
                d.signTimer = 0
                scene.updateDungeon(0.01)
                for (i, exit) in d.exits.enumerated() { exit.node.position = CGPoint(x: d.arena.midX + (i == 0 ? -220 : 220), y: d.arena.midY) }
                for x in stride(from: -240, through: 240, by: 40) as StrideThrough<CGFloat> { for y in stride(from: -340, through: 100, by: 40) as StrideThrough<CGFloat> {
                    scene.cameraNode.position = CGPoint(x: d.arena.midX + x, y: d.arena.midY + y)
                    d.exits.forEach { scene.settleSign($0.node) }
                    let signs = try d.exits.map { try frame($0.node) }, spot = "\(lang) \(size), герой \(x),\(y)"
                    assertApart(d, signs, spot)
                    // Углом пустой подложки задеть кнопку можно (узкий телефон, герой ровно посередине), строкой — нет
                    for exit in d.exits.map(\.node) { for label in try XCTUnwrap(exit.sign).children where label is SKLabelNode {
                        let at = CGPoint(x: exit.position.x + exit.sign!.position.x - scene.cameraNode.position.x,
                                         y: exit.position.y + exit.sign!.position.y - scene.cameraNode.position.y)
                        let row = label.frame.offsetBy(dx: at.x, dy: at.y), zoom = scene.cameraZoom
                        let onScreen = CGRect(x: row.minX / zoom, y: row.minY / zoom, width: row.width / zoom, height: row.height / zoom)
                        for block in blocks { XCTAssertFalse(block.intersects(onScreen), "\(spot): под кнопкой \(block), строка \(onScreen)") }
                    } }
                } }
            }
            // Герой между ходами на обычных местах: обе подписи целиком на экране
            let half = size.width * scene.cameraZoom / 2
            XCTAssertLessThanOrEqual(220 + scene.signWidth / 2, half)
        }
    }
}
