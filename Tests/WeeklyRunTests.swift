import SpriteKit
import XCTest
@testable import HordeEngine

/// Забег недели (`rules.json` → `weeklyRun`): у всех одно и то же, от своего прогресса — ничего, на прогресс — ничего.
/// Правила — свои, классы и оружие — из пакета: проверки годятся любой игре
final class WeeklyRunTests: XCTestCase {
    private var view: SKView!
    private var progress: ProgressionData!
    private var inventory: InventoryData!
    private var history: RunHistory.Stored!
    private var language: Language?
    private var ads: (provider: AdProvider, policy: AdPolicy, ready: Bool, onChange: (() -> Void)?)!

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        inventory = InventoryStore.data
        history = RunHistory.stored
        language = Localization.choice
        ads = (Ads.provider, Ads.policy, Ads.ready, Ads.onChange)
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.tutorialComplete = true
        InventoryStore.data = InventoryData()
        RunSaveStore.clear()
        view = SKView(frame: CGRect(x: 0, y: 0, width: 844, height: 390))
    }

    override func tearDown() {
        view.presentScene(nil)
        RunSaveStore.clear()
        ProgressionStore.data = progress
        InventoryStore.data = inventory
        RunHistory.replace(with: history)
        Localization.choice = language
        Ads.replace(provider: ads.provider, policy: ads.policy, ready: ads.ready)
        Ads.onChange = ads.onChange
        super.tearDown()
    }

    // MARK: Правила

    private func rules(_ json: String) throws -> GameRules.WeeklyRun {
        try JSONDecoder().decode(GameRules.WeeklyRun.self, from: Data(json.utf8))
    }

    /// Те же правила, но прочитанные вместе с пакетом: со всеми проверками
    private func pack(_ json: String?) throws -> GameContent {
        try GameContent { name in
            guard name == "rules", let raw = AssetStore.packData("rules"),
                  var rules = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return AssetStore.packData(name) }
            rules["weeklyRun"] = json.map { try! JSONSerialization.jsonObject(with: Data($0.utf8)) }
            return try? JSONSerialization.data(withJSONObject: rules)
        }
    }

    private func skillIDs(_ count: Int) -> [String] {
        Array(GameContent.current.skills.map(\.id).filter { AbilityType(rawValue: $0) != nil }.prefix(count))
    }

    /// Неделя со всем сразу: прокачка, навыки, награды
    private func sample(_ week: String = "2026-W52", start: Int = 3, revive: Bool = false) throws -> WeeklyRun {
        let skills = skillIDs(2).map { #"{"id": "\#($0)", "count": 3}"# }.joined(separator: ",")
        let upgrades = GameContent.current.upgrades.prefix(4).map { "\"\($0.id)\": 2" }.joined(separator: ",")
        return .forWeek(week, rules: try rules("""
            {"startWave": \(start), "upgrades": {\(upgrades)}, "skills": [\(skills)], "classSkills": 2, "revive": \(revive),
             "rewards": [{"wave": \(start), "coins": 100}, {"wave": \(start + 2), "coins": 250}]}
            """))
    }

    func testMistakesAreErrors() throws {
        XCTAssertNil(try pack(nil).rules.weeklyRun, "нет поля — нет забега недели")
        XCTAssertNoThrow(try pack("{}"), "все поля необязательные")
        for (json, why) in [
            (#"{"classes": ["nobody"]}"#, "нет такого класса"), (#"{"classes": []}"#, "пусто"),
            (#"{"weapons": ["no_such_weapon"]}"#, "нет такого оружия"), (#"{"upgrades": {"nope": 1}}"#, "нет такой прокачки"),
            (#"{"skills": [{"id": "nope", "count": 1}]}"#, "нет такого навыка"),
            (#"{"skills": [{"id": "\#(skillIDs(1)[0])", "count": 0}]}"#, "нет зарядов"),
            (#"{"startWave": 0}"#, "волны с первой"), (#"{"weaponCount": 0}"#, "без оружия"),
            (#"{"rewards": [{"wave": 5, "coins": 10}, {"wave": 3, "coins": 10}]}"#, "награды не по порядку"),
            (#"{"startWave": 6, "rewards": [{"wave": 5, "coins": 10}]}"#, "волну до начала не пройти"),
            (#"{"rewards": [{"wave": 5, "coins": 0}]}"#, "пустая награда"),
            (#"{"starWave": 3}"#, "опечатка в имени"),
        ] {
            XCTAssertThrowsError(try pack(json), why)
        }
    }

    // MARK: Неделя

    private func date(_ text: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: text)) }

    /// Неделя у всех одна — по UTC, с понедельника; на стыке лет — по ISO
    func testWeekIsTheSameEverywhere() throws {
        XCTAssertEqual(WeeklyRun.weekKey(try date("2026-12-20T23:59:59Z")), "2026-W51")
        XCTAssertEqual(WeeklyRun.weekKey(try date("2026-12-21T00:00:00Z")), "2026-W52")
        XCTAssertEqual(WeeklyRun.weekKey(try date("2027-01-03T12:00:00Z")), "2026-W53")
        XCTAssertEqual(WeeklyRun.weekKey(try date("2027-01-04T00:00:00Z")), "2027-W01")
        XCTAssertEqual(WeeklyRun.daysLeft(try date("2026-12-21T00:00:00Z")), 7)
        XCTAssertEqual(WeeklyRun.daysLeft(try date("2026-12-27T23:00:00Z")), 1)
    }

    func testSameWeekSameHero() throws {
        let weeks = (1...40).map { String(format: "2027-W%02d", $0) }
        let runs = try weeks.map { try sample($0) }
        for (week, run) in zip(weeks, runs) {
            XCTAssertEqual(run, try sample(week))
            XCTAssertEqual(run.weapons.count, 2)
            XCTAssertEqual(Set(run.weapons).count, 2, "стволы разные")
            XCTAssertTrue(run.weapons.allSatisfy { !$0.def.evolvedOnly })
        }
        XCTAssertEqual(Set(runs.map(\.seed)).count, weeks.count)
        XCTAssertGreaterThan(Set(runs.map(\.weapons)).count, 5, "недели разные")
        if PlayerClass.allCases.count > 1 { XCTAssertGreaterThan(Set(runs.compactMap(\.playerClass)).count, 1) }
        guard let only = PlayerClass.allCases.last else { return }
        let one = WeeklyRun.forWeek("2027-W05", rules: try rules(#"{"classes": ["\#(only.rawValue)"], "weaponCount": 1}"#))
        XCTAssertEqual(one.playerClass, only)
        XCTAssertEqual(one.weapons.count, 1)
    }

    /// Числа закреплены: сменись они в новой версии игры — у обновившихся был бы другой забег в той же таблице
    func testRandomnessIsPinned() {
        XCTAssertEqual(RunSeed.hash("2026-W52"), 17_604_591_261_605_464_188)
        var g = RunSeed.generator(RunSeed.hash("2026-W52"), "hero", 3)
        XCTAssertEqual(g.next(), 2_269_953_820_987_058_885)
        XCTAssertEqual((0..<8).map { _ in g.index(10) }, [2, 3, 2, 4, 7, 2, 2, 2])
        XCTAssertEqual(g.shuffled(Array(0..<8)), [6, 3, 2, 0, 7, 1, 5, 4])
        XCTAssertEqual(g.unit(), 0.7474515628831906, accuracy: 1e-12)
    }

    /// Свой способ — тот же, что сейчас у Swift: прежние выборы карточек не сдвинулись
    func testOwnRandomMatchesSwift() {
        for seed in 0..<50 as Range<UInt64> {
            var a = SeededGenerator(seed: seed), b = SeededGenerator(seed: seed)
            XCTAssertEqual(a.unit(), Double.random(in: 0..<1, using: &b))
            for count in [1, 2, 3, 7, 100, 12_345] { XCTAssertEqual(a.index(count), Int.random(in: 0..<count, using: &b)) }
            XCTAssertEqual(a.shuffled(Array(0..<20)), Array(0..<20).shuffled(using: &b))
        }
    }

    // MARK: Герой

    private func start(_ weekly: WeeklyRun) throws -> GameScene {
        let scene = GameScene(size: view.bounds.size, weekly: weekly)
        view.presentScene(scene)
        if scene.player == nil { scene.didMove(to: view) }
        view.isPaused = true
        scene.godMode = true
        scene.worldNode.removeAllActions()
        scene.waves.debugHold = true
        return scene
    }

    /// Сохранение, в котором есть всё, что могло бы сделать героя сильнее
    private func maxOut(_ weekly: WeeklyRun) {
        var data = ProgressionData()
        data.tutorialComplete = true
        data.maxWaveReached = 99
        data.prestige = 3
        data.coins = 1_000_000
        data.classSelected = true
        data.selectedClass = PlayerClass.allCases.last { $0 != weekly.playerClass }?.rawValue
        for c in PlayerClass.allCases { data.classKills[c.rawValue] = 1_000_000 }
        for w in WeaponType.allCases { data.weaponKills[w.baseID] = 1_000_000 }
        data.unlockedWeapons = WeaponType.allCases.map(\.rawValue)
        data.weaponLoadout = Array(data.unlockedWeapons.suffix(4))
        for u in GameContent.current.upgrades { data.upgradeLevels[u.id] = u.maxLevel }
        for s in GameContent.current.skills { data.activeSkillCounts[s.id] = 99; data.skillLevels[s.id] = 5 }
        data.skillLoadout = Array(GameContent.current.skills.map(\.id).suffix(4))
        for spec in GameContent.current.classSpecs { data.specChoices[spec.classID] = spec.id }
        if let pal = Companions.all.first {
            data.companion = pal.id
            data.companions = [pal.id: 1_000_000]
        }
        ProgressionStore.data = data
        for _ in 0..<12 { InventoryStore.add(ItemGenerator.random()) }
        for item in InventoryStore.data.backpack { InventoryStore.equip(item.id) }
        XCTAssertFalse(InventoryStore.equipped.isEmpty)
    }

    /// Что в бою зависит от прогресса — строкой
    private func portrait(_ scene: GameScene) -> [String] {
        let weapon = scene.player.weapon
        return [
            "класс \(scene.playerClass?.rawValue ?? "-")", "статы " + Golden.fields(scene.player.stats),
            "оружие \(scene.weaponLoadout.map(\.rawValue))", "урон \(weapon.sustainedDPS)", "магазин \(weapon.effectiveMagazine)",
            "навыки \(scene.abilitySlots.map { "\($0.skillId)×\(scene.skillCount($0.skillId)) \($0.cooldown)" })",
            "монеты за врага \(scene.addCoins(100))", "кошелёк \(scene.purse)", "спутник \(scene.companion?.def.id ?? "-")",
            "волна \(scene.waves.wave)", "карта \(Biome.forWave(scene.waves.wave).name)",
        ]
    }

    /// Главное обещание: новичок и тот, у кого есть всё, выходят в бой одинаковыми
    func testEveryoneIsEqual() throws {
        for week in ["2026-W52", "2027-W01", "2027-W02", "2027-W03"] {
            let weekly = try sample(week)
            ProgressionStore.data = ProgressionData()
            ProgressionStore.data.tutorialComplete = true
            InventoryStore.data = InventoryData()
            let novice = portrait(try start(weekly))
            maxOut(weekly)
            let scene = try start(weekly)
            XCTAssertEqual(novice, portrait(scene))
            XCTAssertEqual(scene.playerClass, weekly.playerClass)
            XCTAssertEqual(scene.weaponLoadout, weekly.weapons)
            XCTAssertNil(scene.companion)
            XCTAssertEqual(scene.abilitySlots.count, weekly.hero.skillLoadout.count)
            // Рюкзак посреди забега: переодеться нельзя, а закрытое окно ничего не пересчитывает от своих вещей
            scene.recomputeStats()
            XCTAssertEqual(novice[1], "статы " + Golden.fields(scene.player.stats))
        }
    }

    /// Усиления забега действуют как обычно
    func testBoostsStillWork() throws {
        let scene = try start(try sample())
        let before = Golden.fields(scene.player.stats)
        let perk = try XCTUnwrap(RunPerk.allCases.first { perk in
            var s = scene.player.stats
            let old = Golden.fields(s)
            perk.def.effect.apply(to: &s)
            return Golden.fields(s) != old
        })
        scene.gainPerk(perk, source: "wave")
        XCTAssertNotEqual(Golden.fields(scene.player.stats), before)
    }

    /// Навыки тратятся из набора недели, свои — целы; полученный в забеге навык встаёт на свободную кнопку
    func testChargesAreTheWeeksOwn() throws {
        let weekly = try sample()
        maxOut(weekly)
        let scene = try start(weekly)
        let mine = ProgressionStore.data.activeSkillCounts
        let id = try XCTUnwrap(weekly.hero.skillLoadout.first)
        let count = scene.skillCount(id)
        XCTAssertGreaterThan(count, 0)
        for left in (0..<count).reversed() {
            XCTAssertTrue(scene.consumeSkill(id))
            XCTAssertEqual(scene.skillCount(id), left)
        }
        XCTAssertFalse(scene.consumeSkill(id), "свои 99 в забеге недели не действуют")
        let fresh = GameContent.current.skills.map(\.id).filter { AbilityType(rawValue: $0) != nil && !weekly.hero.skillLoadout.contains($0) }
        if let new = fresh.first, weekly.hero.skillLoadout.count < GameRules.WeeklyRun.maxSkills {
            scene.gainSkill(new, count: 2)
            XCTAssertEqual(scene.abilitySlots.last?.skillId, new)
            XCTAssertEqual(scene.skillCount(new), 2)
        }
        XCTAssertEqual(ProgressionStore.data.activeSkillCounts, mine)
        XCTAssertEqual(ProgressionStore.data.skillLoadout, Array(GameContent.current.skills.map(\.id).suffix(4)))
    }

    /// Платить можно только заработанным здесь; заработанное остаётся в настоящем кошельке
    func testPurseIsEarnedInTheRun() throws {
        ProgressionStore.data.coins = 50_000
        let scene = try start(try sample())
        XCTAssertEqual(scene.purse, 0)
        let earned = scene.addCoins(200)
        XCTAssertEqual(scene.purse, earned)
        scene.pay(coins: 50, item: "test", category: "test")
        XCTAssertEqual(scene.purse, earned - 50)
        XCTAssertEqual(ProgressionStore.data.coins, 50_000 + earned - 50)
        // Отрезок закрыт, следующая сцена того же забега считает свои монеты с нуля
        scene.finishRunStats(died: true)
        scene.runCoins = 0
        XCTAssertEqual(scene.purse, earned - 50)
    }

    // MARK: Враги и карточки

    private struct Seen: Equatable { let type: EnemyType; let elite: Bool }

    private func enemies(seed: UInt64, wave: Int, rect: CGRect, blocked: Bool) throws -> [Seen] {
        let scene = try start(try sample())
        let waves = WaveSystem(startWave: wave, seed: seed)
        if blocked { waves.isBlocked = { $0.x > 0 } }
        var list: [Seen] = []
        for _ in 0..<4_000 where list.count < waves.total {
            list += waves.update(deltaTime: 0.25, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: scene.player)
                .map { Seen(type: $0.type, elite: $0.isElite) }
        }
        return list
    }

    /// Кто выйдет, решает зерно, а не экран, препятствия и удача
    func testSameEnemiesOnAnyScreen() throws {
        let phone = CGRect(x: -400, y: -200, width: 800, height: 400), pad = CGRect(x: -500, y: -700, width: 1000, height: 1400)
        for wave in [4, 25] {
            let a = try enemies(seed: 7, wave: wave, rect: phone, blocked: false)
            XCTAssertEqual(a.count, WaveSystem.enemyCount(for: wave))
            XCTAssertEqual(a, try enemies(seed: 7, wave: wave, rect: pad, blocked: true))
            XCTAssertNotEqual(a, try enemies(seed: 8, wave: wave, rect: phone, blocked: false))
        }
    }

    /// Те же решения — те же карточки: и сами, и после перевыбора
    func testSameCards() throws {
        func offers(_ week: String) throws -> [[String]] {
            let scene = try start(try sample(week))
            var list: [[String]] = []
            for wave in [4, 7, 10] {
                scene.waves.debugSetWave(wave)
                scene.preparePerks(source: "wave")
                list.append(scene.run.pending?.perks ?? [])
                scene.addCoins(10_000)
                if scene.usePerkTool(.reroll, on: nil) { list.append(scene.run.pending?.perks ?? []) }
                if let perk = scene.run.pending?.perks.first.flatMap(RunPerk.init(rawValue:)) { scene.gainPerk(perk, source: "wave") }
            }
            return list
        }
        let first = try offers("2027-W07")
        XCTAssertEqual(first, try offers("2027-W07"))
        XCTAssertNotEqual(first, try offers("2027-W08"))
        XCTAssertGreaterThan(Set(first).count, 1)
    }

    // MARK: Прогресс и результат

    /// Забег недели не двигает ничего, кроме монет и записи о себе
    func testProgressIsUntouched() throws {
        let weekly = try sample()
        maxOut(weekly)
        ProgressionStore.data.maxWaveReached = 2
        let before = ProgressionStore.data, records = RunHistory.records
        let scene = try start(weekly)
        scene.pendingKills = 40; scene.pendingElites = 3; scene.pendingBosses = 1
        scene.pendingWeaponKills = [weekly.weapons[0].baseID: 40]
        scene.kills = 40
        scene.addCoins(500)
        scene.waveStarted(30)
        scene.waveCompleted(30, wasBoss: false)
        scene.finishRunStats(died: true)
        var after = ProgressionStore.data
        XCTAssertGreaterThan(after.coins, before.coins)
        XCTAssertNotNil(after.weeklyRun)
        // Счётчик всех убийств за всё время — просто число в «Рекордах», в него идёт и задание дня
        XCTAssertEqual(after.totalKills, before.totalKills + 40)
        after.totalKills = before.totalKills
        after.coins = before.coins
        after.weeklyRun = nil
        XCTAssertEqual(Golden.fields(after), Golden.fields(before))
        XCTAssertEqual(RunHistory.records.bestWave, records.bestWave)
        XCTAssertEqual(RunHistory.records.mostKills, records.mostKills)
        XCTAssertEqual(RunHistory.records.mostCoins, records.mostCoins)
        XCTAssertEqual(RunHistory.runs.first?.weekly, true)
        XCTAssertEqual(RunHistory.runs.first?.kills, 40)
    }

    /// Незаконченный обычный забег ждёт своего часа, а забег недели на диск не пишется
    func testOwnRunWaits() throws {
        try XCTSkipUnless(RunSaveStore.isEnabled, "пакет не включил resumeRun")
        let own = GameScene(size: view.bounds.size, startWave: 2)
        view.presentScene(own)
        if own.player == nil { own.didMove(to: view) }
        own.gainPerk(RunPerk.allCases[0], source: "wave")
        own.saveRun()
        let saved = try XCTUnwrap(RunSaveStore.current())
        let scene = try start(try sample())
        XCTAssertFalse(scene.savesRun)
        scene.gainPerk(RunPerk.allCases[0], source: "wave")
        scene.saveRun()
        XCTAssertEqual(RunSaveStore.current(), saved)
    }

    func testPointsOnlyGrow() {
        func p(_ wave: Int, _ killed: Int, cleared: Bool = false) -> Int {
            WeeklyRun.points(startWave: 4, wave: wave, isCleared: cleared, killed: killed, total: 30)
        }
        let line = [p(4, 0), p(4, 1), p(4, 29), p(4, 30), p(4, 30, cleared: true), p(5, 1), p(5, 30), p(5, 30, cleared: true), p(9, 0)]
        XCTAssertEqual(line, line.sorted())
        XCTAssertEqual(p(4, 0), 0)
        XCTAssertEqual(p(4, 500), 999, "призванными волну не заменить")
        XCTAssertEqual(p(4, 0, cleared: true), 1000)
        XCTAssertEqual(p(5, 0), 1000, "между волнами результат не падает")
        XCTAssertEqual(p(4, -3), 0)
    }

    func testRewardsOncePerWeek() throws {
        let weekly = try sample("2027-W10", start: 3)
        var data = ProgressionData()
        XCTAssertEqual(weekly.claimRewards(clearedWave: 2, data: &data), 0)
        XCTAssertEqual(weekly.claimRewards(clearedWave: 3, data: &data), 100)
        XCTAssertEqual(weekly.claimRewards(clearedWave: 4, data: &data), 0)
        XCTAssertEqual(weekly.claimRewards(clearedWave: 9, data: &data), 250)
        XCTAssertEqual(weekly.claimRewards(clearedWave: 9, data: &data), 0, "вторая попытка — без наград")
        XCTAssertTrue(weekly.record(points: 5_000, data: &data))
        XCTAssertFalse(weekly.record(points: 4_000, data: &data))
        XCTAssertEqual(WeeklyRunState.current(data, week: "2027-W10").best, 5_000)
        XCTAssertEqual(data.coins, 350)
        let next = try sample("2027-W11", start: 3)
        XCTAssertNil(WeeklyRunState.current(data, week: "2027-W11").best)
        XCTAssertEqual(next.claimRewards(clearedWave: 9, data: &data), 350, "новая неделя — новые награды")
        let copy = try JSONDecoder().decode(ProgressionData.self, from: JSONEncoder().encode(data))
        XCTAssertEqual(copy.weeklyRun, data.weeklyRun)
    }

    func testWaveClearedPaysAndRecords() throws {
        let weekly = try sample(WeeklyRun.weekKey(), start: 3)
        let scene = try start(weekly)
        let coins = ProgressionStore.data.coins
        XCTAssertNil(ProgressionStore.data.weeklyRun)
        scene.weeklyWaveCleared(3)
        XCTAssertEqual(ProgressionStore.data.coins, coins + 100)
        XCTAssertEqual(scene.purse, 0, "награда недели — мимо забега: у второй попытки её не будет")
        XCTAssertNotNil(ProgressionStore.data.weeklyRun?.best)
        XCTAssertEqual(ProgressionStore.data.weeklyRun?.claimed, [3])
    }

    func testUnlock() throws {
        let rules = try rules(#"{"unlockWave": 6}"#)
        var data = ProgressionData()
        XCTAssertFalse(WeeklyRun.isUnlocked(data, rules: rules))
        data.maxWaveReached = 6
        XCTAssertTrue(WeeklyRun.isUnlocked(data, rules: rules))
        data.maxWaveReached = 1
        data.prestige = 1
        XCTAssertTrue(WeeklyRun.isUnlocked(data, rules: rules), "после престижа волны начались заново, а открытое — открыто")
    }

    // MARK: Гибель и боссы

    private func gameOver(_ weekly: WeeklyRun) throws -> GameOverOverlay {
        let scene = try start(weekly)
        // Здоровье есть — экран поражения сразу, без кадров смерти
        scene.gameOver()
        return try XCTUnwrap(scene.overlay as? GameOverOverlay)
    }

    private func texts(_ node: SKNode) -> [String] {
        var list: [String] = []
        node.enumerateChildNodes(withName: "//*") { child, _ in if let text = (child as? SKLabelNode)?.text { list.append(text) } }
        return list
    }

    func testDeathShowsPoints() throws {
        Localization.choice = .en
        let weekly = try sample(WeeklyRun.weekKey())
        weekly.record(points: 7_400, data: &ProgressionStore.data)
        let dead = try gameOver(weekly)
        let lines = texts(dead)
        XCTAssertTrue(lines.contains { $0.filter(\.isNumber).contains("7400") }, "\(lines)")
        XCTAssertFalse(lines.contains { $0.contains("Survived") }, "\(lines)")
    }

    /// Ролик загружен, но второй шанс — только если его разрешили правила недели
    func testReviveOnlyIfAllowed() throws {
        var config = AdConfig()
        config.enabled = true
        config.units = AdConfig.Units(revive: "r", doubleCoins: "d", chest: "c", interstitial: "i")
        Ads.replace(provider: FakeAdProvider(), policy: AdPolicy(config: config))
        XCTAssertTrue(Ads.canRevive(revivedThisRun: false, daily: false))
        XCTAssertNil(try gameOver(try sample()).reviveButton)
        XCTAssertNotNil(try gameOver(try sample(revive: true)).reviveButton)
    }

    /// После босса — только карточка усиления: ни класса, ни ветки, ни окна «в Арсенал», и сразу следующая волна
    func testBossWaveGoesOn() throws {
        let boss = GameRules.current.waves.nextBossWave(after: 1)
        let scene = try start(try sample(start: boss))
        let waves = scene.waves, classBefore = scene.playerClass, rect = CGRect(x: -300, y: -200, width: 600, height: 400)
        waves.debugHold = false
        waves.skipSpawning()
        for wait in [0.1, WaveSystem.bossIntroDuration + 0.1, 0.1] {
            _ = waves.update(deltaTime: wait, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: scene.player)
        }
        XCTAssertEqual(waves.phase, .awaitingContinue)
        XCTAssertEqual(scene.run.afterBoss, boss)
        scene.showAfterBoss(boss)
        if GameRules.current.perkChoice?.isDue(after: boss, boss: true) ?? true {
            let cards = try XCTUnwrap(scene.overlay as? PerkChoiceOverlay)
            let perk = try XCTUnwrap(scene.run.pending?.perks.first.flatMap(RunPerk.init(rawValue:)))
            cards.onSelect?(perk)
            XCTAssertEqual(scene.run.perks, [perk])
        }
        XCTAssertNil(scene.overlay)
        XCTAssertEqual(scene.state, .playing)
        XCTAssertEqual(waves.wave, boss + 1)
        XCTAssertEqual(waves.phase, .spawning)
        XCTAssertNil(scene.run.afterBoss)
        XCTAssertEqual(scene.playerClass, classBefore)
        XCTAssertFalse(ProgressionStore.data.classSelected, "свой класс выберут в своём забеге")
        XCTAssertEqual(ProgressionStore.data.maxWaveReached, ProgressionData().maxWaveReached)
    }

    /// Событие у всех попыток одно: вещь из него добывали бы снова и снова — вместо неё её цена
    func testItemRewardsBecomeCoins() throws {
        let reward = try JSONDecoder().decode(RunEventDef.Reward.self, from: Data(#"{"item": "legendary"}"#.utf8))
        var rng = RunSeed.generator(1, "test")
        let scene = try start(try sample())
        let before = Golden.fields(InventoryStore.data)
        for _ in 0..<30 {
            let had = scene.purse
            XCTAssertEqual(scene.grant(reward, source: "event", using: &rng).count, 1)
            XCTAssertGreaterThan(scene.purse, had)
        }
        XCTAssertEqual(Golden.fields(InventoryStore.data), before)
        XCTAssertTrue(scene.drops.isEmpty)
        let own = GameScene(size: view.bounds.size, startWave: 2)
        view.presentScene(own)
        if own.player == nil { own.didMove(to: view) }
        _ = own.grant(reward, source: "event", using: &rng)
        XCTAssertEqual(InventoryStore.data.backpack.count, 1, "в обычном забеге — вещь")
        XCTAssertEqual(own.runCoins, 0)
    }

    // MARK: Окна

    private static let sizes = [CGSize(width: 667, height: 375), CGSize(width: 844, height: 390), CGSize(width: 956, height: 440),
                                CGSize(width: 744, height: 1133), CGSize(width: 1032, height: 1376)]

    private func assertFits(_ overlay: DialogOverlay, _ note: String) {
        let nodes = overlay.children.dropFirst().filter { !($0 is SKSpriteNode && ($0 as? SKSpriteNode)?.texture == nil) }
        let half = CGSize(width: overlay.sceneSize.width / 2, height: overlay.sceneSize.height / 2)
        for (i, a) in nodes.enumerated() {
            let frame = a.calculateAccumulatedFrame()
            XCTAssertTrue(frame.minX > -half.width && frame.maxX < half.width && frame.minY > -half.height && frame.maxY < half.height, "\(note): \(a)")
            if let label = a as? SKLabelNode {
                XCTAssertGreaterThanOrEqual(label.fontSize * label.xScale, 9, "\(note) «\(label.text ?? "")»")
            }
            for b in nodes.dropFirst(i + 1) {
                let cross = frame.intersection(b.calculateAccumulatedFrame())
                XCTAssertFalse(!cross.isNull && cross.width > 1 && cross.height > 1, "\(note): \(a) × \(b)")
            }
        }
    }

    func testWindowsFit() throws {
        let weekly = try sample("2027-W10", start: 3)
        let long = WeeklyRun(week: weekly.week, playerClass: weekly.playerClass, weapons: weekly.weapons, rules: try rules("""
            {"unlockWave": 15, "rewards": [{"wave": 10, "coins": 1500}, {"wave": 15, "coins": 2500}, {"wave": 20, "coins": 4000}, {"wave": 25, "coins": 6000}]}
            """))
        for language in Language.allCases {
            Localization.choice = language
            for size in Self.sizes {
                for (unlocked, best, board) in [(true, nil, false), (true, 21_345, true), (false, nil, true)] as [(Bool, Int?, Bool)] {
                    let state = WeeklyRunState(week: weekly.week, best: best, claimed: best == nil ? [] : [10, 15])
                    let window = WeeklyOverlay(sceneSize: size, weekly: long, state: state, unlocked: unlocked, daysLeft: 7, hasBoard: board)
                    assertFits(window, "\(language) \(size) открыт \(unlocked)")
                    let buttons = window.children.compactMap { $0 as? GameButton }
                    XCTAssertEqual(buttons.count, (unlocked ? 2 : 1) + (board ? 1 : 0))
                    XCTAssertEqual(buttons.contains { $0.role == .main }, unlocked)
                }
                let summary = L("Wave %d · %d points · week's best %d", 27, 26_999, 31_000)
                assertFits(GameOverOverlay(sceneSize: size, wave: 27, coins: 12_345, kills: 1_234, retryTitle: L("TRY AGAIN"), summary: summary),
                           "\(language) \(size) гибель")
            }
        }
    }

    /// Инвентарь в забеге недели: только герой — вещей, сетов и продажи нет, кнопки навыков — его
    func testInventoryShowsTheWeeksHero() throws {
        let weekly = try sample()
        maxOut(weekly)
        let scene = try start(weekly)
        for language in Language.allCases {
            Localization.choice = language
            scene.presentInventory(tab: .backpack)
            let window = try XCTUnwrap(scene.overlay as? InventoryOverlay)
            var tabs = 0
            window.enumerateChildNodes(withName: "//tab") { _, _ in tabs += 1 }
            XCTAssertEqual(tabs, 1)
            let lines = texts(window)
            XCTAssertFalse(lines.contains(L("SELL ALL")))
            for item in InventoryStore.equipped + InventoryStore.data.backpack { XCTAssertFalse(lines.contains(item.displayName)) }
            XCTAssertTrue(lines.contains("\(weekly.hero.activeSkillCounts.values.first ?? 0)"))
            if weekly.playerClass != nil { XCTAssertTrue(lines.contains("0/\(ClassMastery.maxLevel)"), "мастерство — героя недели") }
            XCTAssertEqual(window.focusAreas.count, 0, "нажимать не на что")
            scene.dismissOverlay()
        }
    }

    /// Раскладка меню этого пакета: есть забег недели — есть и кнопка, на телефоне и iPad
    func testMenuHasTheButton() throws {
        XCTAssertEqual(MenuLayout.Action.weekly.isAvailable, GameRules.current.weeklyRun != nil)
        try XCTSkipIf(GameRules.current.weeklyRun == nil, "в пакете нет забега недели")
        for pad in [false, true] {
            XCTAssertTrue(MenuLayout.current.screen(pad: pad).elements.contains { !$0.hidden && $0.action == .weekly }, "pad=\(pad)")
        }
    }

    // MARK: Game Center и старые записи

    private final class Client: GameCenterClient {
        var isAuthenticated = true
        var playerKey: String? = "p1"
        var log: [String] = []
        func submit(score: Int, leaderboard: String, done: @escaping (Bool) -> Void) { log.append("\(leaderboard)=\(score)"); done(true) }
        func unlock(achievement: String, done: @escaping (Bool) -> Void) { done(true) }
    }

    private func defaults() throws -> UserDefaults {
        let name = "weekly.tests"
        let d = try XCTUnwrap(UserDefaults(suiteName: name))
        d.removePersistentDomain(forName: name)
        return d
    }

    func testBoardGetsOnlyThisWeeksBest() throws {
        let client = Client()
        let center = GameCenter(config: .init(leaderboards: .init(weekly: "weekly")), client: client, defaults: try defaults())
        let week = WeeklyRun.weekKey()
        center.weeklyFinished(week: week, points: 3_000)
        center.weeklyFinished(week: week, points: 2_000)
        center.weeklyFinished(week: week, points: 4_500)
        XCTAssertEqual(client.log, ["weekly=3000", "weekly=4500"], "хуже отправленного — не шлём")
        client.isAuthenticated = false
        center.weeklyFinished(week: week, points: 6_000)
        client.isAuthenticated = true
        center.flush(week: "2099-W01")
        XCTAssertEqual(client.log.count, 2, "прошлая неделя в новую таблицу не идёт")
        client.log = []
        center.weeklyFinished(week: week, points: 7_000)
        client.playerKey = "p2"
        center.flush()
        XCTAssertEqual(client.log, ["weekly=7000", "weekly=7000"], "другой аккаунт получает результат заново")
        let without = GameCenter(config: .init(leaderboards: .init(daily: "d")), client: client, defaults: try defaults(), key: "other")
        without.weeklyFinished(week: week, points: 9_000)
        XCTAssertNil(without.state.weekly)
    }

    /// Состояние и история прежней версии читаются: новые поля необязательные
    func testOldRecordsStillOpen() throws {
        let old = #"{"scores":{"wave":12},"daily":700,"dailyDay":"2026-12-22","sent":{"kills":5},"pending":["a"],"unlocked":["b"],"evolutions":[],"synergies":[]}"#
        let state = try JSONDecoder().decode(GameCenter.State.self, from: Data(old.utf8))
        XCTAssertEqual(state.scores, ["wave": 12])
        XCTAssertEqual(state.pending, ["a"])
        XCTAssertNil(state.weekly)
        let run = RunRecord(date: Date(timeIntervalSince1970: 5), startWave: 1, endWave: 3, kills: 5, coins: 6, seconds: 7, bosses: 0, weapons: [], died: true)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: JSONEncoder().encode(run)) as? [String: Any])
        json["weekly"] = nil
        XCTAssertNil(try JSONDecoder().decode(RunRecord.self, from: JSONSerialization.data(withJSONObject: json)).weekly)
        XCTAssertNil(try JSONDecoder().decode(ProgressionData.self, from: Data("{}".utf8)).weeklyRun)
    }
}
