import SpriteKit
import XCTest
@testable import HordeEngine

/// Полигон (18.12.2026): после выхода сохранение — до байта как при входе, пока он идёт — на диск ничего;
/// волна повторяется или стоит после закрытия; карта на выбор; вкладка помещается и в меню
final class SandboxTests: XCTestCase {
    private let keys = ["zs_ios_progression", "zs_ios_inventory", "zs_run_history"]
    private var progress = ProgressionData()
    private var inventory = InventoryData()

    override func setUp() {
        super.setUp()
        progress = ProgressionStore.data
        inventory = InventoryStore.data
    }

    override func tearDown() {
        Sandbox.exit()
        Sandbox.resetSetup()
        ProgressionStore.data = progress
        InventoryStore.data = inventory
        super.tearDown()
    }

    private func bytes() -> [Data?] { keys.map { UserDefaults.standard.data(forKey: $0) } }

    private func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(value)
    }

    /// Содержимое сохранения на диске — с ключами по порядку (порядок ключей JSONEncoder не гарантирован);
    /// ключа нет — значение по умолчанию, как при загрузке
    private func disk() throws -> [Data] {
        let d = UserDefaults.standard
        func value<T: Codable>(_ key: String, _ fallback: T) throws -> Data {
            guard let raw = d.data(forKey: key) else { return try json(fallback) }
            return try json(JSONDecoder().decode(T.self, from: raw))
        }
        return [try value(keys[0], ProgressionData()), try value(keys[1], InventoryData()),
                try value(keys[2], RunHistory.Stored())]
    }

    /// Всё, что меняет забег и DEV-панель, — в памяти; на диск не пишется; выход возвращает снимок
    func testExitRestoresSaveExactly() throws {
        try roundTrip()
        // То же на чистой истории забегов, когда её ключа на диске ещё нет
        let history = RunHistory.stored
        let raw = UserDefaults.standard.data(forKey: keys[2])
        defer {
            RunHistory.debugRestore(history)
            UserDefaults.standard.set(raw, forKey: keys[2])
        }
        RunHistory.debugRestore(RunHistory.Stored())
        UserDefaults.standard.removeObject(forKey: keys[2])
        try roundTrip()
        XCTAssertNil(UserDefaults.standard.data(forKey: keys[2]), "полигон не создал историю на диске")
    }

    private func roundTrip() throws {
        InventoryStore.data = InventoryStore.data
        RunHistory.debugRestore(RunHistory.stored)
        ProgressionStore.saveNow()
        let before = [try json(ProgressionStore.data), try json(InventoryStore.data), try json(RunHistory.stored)]
        XCTAssertEqual(try disk(), before)

        // Вход дописывает несохранённое — дальше на диске не меняется ни байта
        Sandbox.enter()
        let written = bytes()
        XCTAssertTrue(ProgressionStore.savingDisabled)
        ProgressionStore.data.coins += 12345
        ProgressionStore.data.selectedClass = PlayerClass.slammer.rawValue
        ProgressionStore.data.skillLoadout = ["airstrike", "ground_slam"]
        ProgressionStore.reachWave(ProgressionStore.data.maxWaveReached + 77)
        InventoryStore.data.backpack.removeAll()
        InventoryStore.add(ItemGenerator.random(allowed: [.legendary]))
        RunHistory.add(RunRecord(date: Date(), startWave: 1, endWave: 999, kills: 5, coins: 5, seconds: 5,
                                 bosses: 0, playerClass: nil, weapons: [WeaponType.starting.rawValue], died: true))
        ProgressionStore.saveNow()
        // Отложенная запись (конец кадра) тоже не проходит
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(bytes(), written, "в полигоне на диск ничего не пишется")
        XCTAssertNotEqual(try json(ProgressionStore.data), before[0], "в памяти полигон идёт как забег")

        Sandbox.exit()
        XCTAssertFalse(ProgressionStore.savingDisabled)
        XCTAssertEqual([try json(ProgressionStore.data), try json(InventoryStore.data), try json(RunHistory.stored)], before)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        ProgressionStore.saveNow()
        XCTAssertEqual(try disk(), before, "после выхода на диске то же, что до входа")
    }

    /// Повторный вход и выход без входа ничего не ломают
    func testEnterTwiceExitOnce() throws {
        let progressBefore = try json(ProgressionStore.data)
        Sandbox.exit()
        Sandbox.enter()
        ProgressionStore.data.coins += 1
        Sandbox.enter()
        ProgressionStore.data.coins += 1
        Sandbox.exit()
        XCTAssertEqual(try json(ProgressionStore.data), progressBefore)
        XCTAssertFalse(Sandbox.isActive)
    }

    private func finish(_ waves: WaveSystem, hero: PlayerEntity, boss: Bool) {
        let rect = CGRect(x: -300, y: -200, width: 600, height: 400)
        waves.skipSpawning()
        _ = waves.update(deltaTime: 0.1, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: hero)
        if boss {
            XCTAssertEqual(waves.phase, .bossIntro)
            _ = waves.update(deltaTime: WaveSystem.bossIntroDuration + 0.1, aliveEnemies: 0, bossAlive: false,
                             visibleRect: rect, target: hero)
            XCTAssertEqual(waves.phase, .bossFight)
            _ = waves.update(deltaTime: 0.1, aliveEnemies: 0, bossAlive: false, visibleRect: rect, target: hero)
            XCTAssertEqual(waves.phase, .awaitingContinue)
            waves.continueAfterBoss()
        } else {
            XCTAssertEqual(waves.phase, .breakTime)
            _ = waves.update(deltaTime: WaveSystem.breakDuration + 0.1, aliveEnemies: 0, bossAlive: false,
                             visibleRect: rect, target: hero)
        }
    }

    /// REPEAT — та же волна заново; STOP — та же и стоит; NEXT — как в забеге. И на боссе
    func testAfterWaveModes() {
        let hero = PlayerEntity(playerClass: nil, weapon: .starting)
        for start in [3, 10] {
            let boss = start % 10 == 0
            let again = WaveSystem(startWave: start)
            again.repeatWave = true
            var started: [Int] = []
            again.onWaveStarted = { started.append($0) }
            finish(again, hero: hero, boss: boss)
            XCTAssertEqual(again.wave, start)
            XCTAssertEqual(started, [start])
            XCTAssertFalse(again.debugHold)
            XCTAssertEqual(again.phase, .spawning)
            XCTAssertEqual(again.spawned, 0)

            let stop = WaveSystem(startWave: start)
            stop.repeatWave = true
            stop.holdNextWave = true
            finish(stop, hero: hero, boss: boss)
            XCTAssertEqual(stop.wave, start)
            XCTAssertTrue(stop.debugHold, "после волны \(start) новая стоит")

            let next = WaveSystem(startWave: start)
            finish(next, hero: hero, boss: boss)
            XCTAssertEqual(next.wave, start + 1)
            XCTAssertFalse(next.debugHold)
        }
    }

    /// По умолчанию после волны — STOP (просьба: «чтобы дальше прогресс не шёл»)
    func testDefaultIsStop() {
        Sandbox.resetSetup()
        XCTAssertEqual(Sandbox.afterWave, .stop)
        XCTAssertFalse(Sandbox.enemies)
    }

    /// Волна на месте: номер, счётчики и фаза с начала
    func testDebugStartWave() {
        let waves = WaveSystem(startWave: 7)
        waves.skipSpawning()
        var started: [Int] = []
        waves.onWaveStarted = { started.append($0) }
        waves.debugStart(wave: 40)
        XCTAssertEqual(waves.wave, 40)
        XCTAssertEqual(waves.spawned, 0)
        XCTAssertEqual(waves.total, WaveSystem.enemyCount(for: 40))
        XCTAssertEqual(waves.phase, .spawning)
        XCTAssertEqual(started, [40])
        waves.debugStart(wave: -5)
        XCTAssertEqual(waves.wave, 1)
    }

    /// Карта полигона — у сцены с самого начала; вне полигона — по волне
    func testSandboxMap() {
        let size = CGSize(width: 956, height: 440)
        let other = GameContent.current.biomes.waveOrder.last!, first = Biome.forWave(1).name
        Sandbox.mapName = other
        let outside = GameScene(size: size, startWave: 1).devSections(.sandbox)
        XCTAssertTrue(outside.last?.title.contains(first.uppercased()) ?? false, outside.last?.title ?? "")
        Sandbox.enter()
        let inside = GameScene(size: size, startWave: 1).devSections(.sandbox)
        XCTAssertTrue(inside.last?.title.contains(other.uppercased()) ?? false, inside.last?.title ?? "")
        XCTAssertTrue(inside.first?.actions.map(\.title).contains("EXIT SANDBOX") ?? false)
    }

    /// Все карты есть среди биомов, подписи не длиннее 13 знаков, без повторов
    func testMapList() {
        let maps = Sandbox.maps
        XCTAssertEqual(maps.count, Biome.all.count)
        XCTAssertEqual(Set(maps).count, maps.count)
        XCTAssertEqual(maps.first, GameContent.current.biomes.waveOrder.first)
        for map in maps {
            XCTAssertNotNil(Biome.all.first { $0.name == map }, map)
            XCTAssertLessThanOrEqual(Sandbox.title(map).count, 13, map)
        }
    }

    /// Окно полигона в меню: настройки и START на всех экранах, подписи читаемы
    func testMenuPanelFits() {
        var started = 0
        for size in [CGSize(width: 667, height: 375), CGSize(width: 956, height: 440), CGSize(width: 744, height: 1133)] {
            let sections = GameScene.sandboxSections(scene: nil) { started += 1 }
            let panel = DevPanelOverlay(sceneSize: size, tab: .sandbox, tabs: [.sandbox]) { _ in
                GameScene.sandboxSections(scene: nil) { started += 1 }
            }
            XCTAssertEqual(panel.tabButtons.count, 1)
            XCTAssertEqual(panel.gridButtons.count, sections.reduce(0) { $0 + $1.actions.count })
            XCTAssertTrue(sections[0].actions.map(\.title).contains("START"))
            for button in panel.gridButtons {
                XCTAssertGreaterThanOrEqual(button.label?.fontSize ?? 0, 9, "\(size) «\(button.label?.text ?? "")»")
                XCTAssertGreaterThanOrEqual(button.position.y - DevPanelOverlay.buttonHeight / 2, panel.bottomY + 17)
            }
            sections[0].actions.first { $0.title == "START" }?.run()
        }
        XCTAssertEqual(started, 3)
        XCTAssertFalse(Sandbox.isActive, "START из теста не входит в полигон — только меню")
    }
}
