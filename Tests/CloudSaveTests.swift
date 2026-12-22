import XCTest
@testable import HordeEngine

/// Облако (`CloudSave`): ни в одной ветке прогресс не пропадает молча
final class CloudSaveTests: XCTestCase {
    private final class Cloud: CloudStore {
        var values: [String: Data] = [:]
        var writes = 0
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data; writes += 1 }
        func synchronize() -> Bool { true }
    }

    /// Устройство игрока: своё сохранение (число монет и волна) и своя связь с облаком
    private final class Device {
        var coins: Int, wave: Int, runs: Int
        let defaults: UserDefaults
        let name: String
        private(set) var cloud: CloudSave!
        private let store: Cloud
        var readable = true

        init(_ name: String, _ store: Cloud, coins: Int = 0, wave: Int = 1) {
            self.name = name; self.store = store; self.coins = coins; self.wave = wave
            runs = coins > 0 ? 1 : 0
            defaults = UserDefaults(suiteName: "cloud_tests_" + name)!
            defaults.removePersistentDomain(forName: "cloud_tests_" + name)
            relaunch()
        }

        func relaunch() {
            cloud = CloudSave(store: store, defaults: defaults, device: name, load: { [unowned self] in
                var s = CloudSave.Save(progress: Data("{\"coins\":\(self.coins),\"wave\":\(self.wave)}".utf8), inventory: Data("[]".utf8), history: Data("{}".utf8))
                s.wave = self.wave; s.coins = self.coins; s.isFresh = self.coins == 0 && self.wave == 1
                return s
            }, apply: { [unowned self] save in
                guard self.readable else { return false }
                self.coins = save.coins; self.wave = save.wave
                return true
            })
        }

        func play(coins: Int, wave: Int) { self.coins = coins; self.wave = wave }
        func newGame() { cloud.willStartOver(); coins = 0; wave = 1 }
        @discardableResult func sync(_ canReplace: Bool = true) -> CloudSave.Outcome { cloud.sync(canReplace: canReplace) }
    }

    private func inCloud(_ store: Cloud) throws -> CloudSave.Snapshot {
        try JSONDecoder().decode(CloudSave.Snapshot.self, from: XCTUnwrap(store.values[CloudSave.saveKey]))
    }

    func testUploadsAndStaysQuiet() throws {
        let store = Cloud(), a = Device("a", store)
        XCTAssertEqual(a.sync(), .nothing, "пустое сохранение не отправляется: облако могло не загрузиться")
        a.play(coins: 100, wave: 5)
        XCTAssertEqual(a.sync(), .uploaded)
        let writes = store.writes
        XCTAssertEqual(a.sync(), .nothing)
        a.relaunch()
        XCTAssertEqual(a.sync(), .nothing)
        XCTAssertEqual(store.writes, writes, "без изменений облако не переписывается")
        a.play(coins: 200, wave: 6)
        XCTAssertEqual(a.sync(false), .uploaded, "отправлять можно и из забега")
        XCTAssertEqual(try inCloud(store).coins, 200)
    }

    func testNewDeviceIsRestored() {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store)
        a.sync()
        XCTAssertEqual(b.sync(false), .nothing, "в забеге местное не меняется")
        XCTAssertEqual(b.wave, 1)
        XCTAssertEqual(b.sync(), .adopted(restored: true))
        XCTAssertEqual(b.coins, 500)
    }

    /// По очереди на двух устройствах — без вопросов
    func testTurnsOnTwoDevicesNeedNoQuestions() {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store)
        a.sync(); b.sync()
        b.play(coins: 700, wave: 22)
        XCTAssertEqual(b.sync(), .uploaded)
        XCTAssertEqual(a.sync(), .adopted(restored: false))
        XCTAssertEqual(a.coins, 700)
        XCTAssertEqual(a.cloud.backups.first?.coins, 500, "прежнее — в запасной копии")
        a.play(coins: 900, wave: 23)
        XCTAssertEqual(a.sync(), .uploaded)
        XCTAssertEqual(b.sync(), .adopted(restored: false))
        XCTAssertEqual(b.coins, 900)
    }

    /// Играли на обоих без сети — вопрос; облако до ответа не тронуто
    func testBothPlayedAsks() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store)
        a.sync(); b.sync()
        a.play(coins: 600, wave: 21); b.play(coins: 5_000, wave: 30)
        a.sync()
        let before = store.values
        XCTAssertEqual(b.sync(false), .conflict)
        XCTAssertEqual(b.sync(), .conflict)
        XCTAssertEqual(store.values, before)
        XCTAssertEqual(b.coins, 5_000)
        XCTAssertEqual(b.cloud.conflict?.coins, 600)
        XCTAssertTrue(b.cloud.resolve(.device))
        XCTAssertEqual(try inCloud(store).coins, 5_000)
        XCTAssertEqual(b.cloud.backups.first?.coins, 600, "отвергнутое облако — в запасной копии")
        XCTAssertEqual(b.sync(), .nothing)
    }

    func testChoosingCloudKeepsBackup() {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store, coins: 40, wave: 3)
        a.sync()
        XCTAssertEqual(b.sync(), .conflict)
        XCTAssertTrue(b.cloud.resolve(.cloud))
        XCTAssertEqual(b.coins, 500)
        XCTAssertEqual(b.cloud.backups.first?.coins, 40)
        XCTAssertEqual(b.sync(), .nothing)
    }

    /// «Решить позже»: ничего не меняется до следующего запуска, там — снова вопрос
    func testLater() {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store, coins: 40, wave: 3)
        a.sync(); b.sync()
        let before = store.values
        XCTAssertTrue(b.cloud.resolve(.later))
        b.play(coins: 60, wave: 4)
        XCTAssertEqual(b.sync(), .nothing)
        XCTAssertEqual(store.values, before)
        b.relaunch()
        XCTAssertEqual(b.sync(), .conflict)
    }

    /// Облако изменилось, пока окно открыто: старый ответ не применяется
    func testStaleAnswerIsRefused() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store, coins: 40, wave: 3)
        a.sync(); b.sync()
        a.play(coins: 800, wave: 25); a.sync()
        XCTAssertFalse(b.cloud.resolve(.device))
        XCTAssertEqual(try inCloud(store).coins, 800)
        XCTAssertEqual(b.sync(), .conflict)
        XCTAssertEqual(b.cloud.conflict?.coins, 800)
    }

    // MARK: NEW GAME

    /// Облако с прогрессом другого устройства — только после ответа, а другое устройство пустое молча не примет
    func testNewGameDoesNotEraseAnotherDevice() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store)
        a.sync(); b.sync()
        b.newGame()
        XCTAssertEqual(b.cloud.backups.first?.coins, 500)
        XCTAssertEqual(b.sync(), .conflict)
        b.play(coins: 10, wave: 2)
        XCTAssertEqual(b.sync(), .conflict)
        XCTAssertEqual(try inCloud(store).coins, 500)
        XCTAssertTrue(b.cloud.resolve(.device))
        XCTAssertEqual(try inCloud(store).coins, 10)
        XCTAssertEqual(a.sync(), .conflict, "первое устройство спросит само")
        XCTAssertEqual(a.coins, 500)
    }

    /// Облако целиком своё: игрок уже подтвердил сброс — без второго вопроса, прежнее — рядом
    func testNewGameOnOnlyDevice() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20)
        a.sync()
        a.newGame()
        a.play(coins: 10, wave: 2)
        XCTAssertEqual(a.sync(), .uploaded)
        XCTAssertEqual(try inCloud(store).coins, 10)
        let previous = try JSONDecoder().decode(CloudSave.Snapshot.self, from: XCTUnwrap(store.values[CloudSave.previousKey]))
        XCTAssertEqual(previous.coins, 500)
        // Устройство, которое успело взять прежнее, примет новое только по ответу
        let b = Device("b", store, coins: 500, wave: 20)
        XCTAssertEqual(b.sync(), .conflict)
    }

    // MARK: Сбои

    /// Наша отправка проиграла гонку, в облаке — предок: отправить ещё раз, не спрашивая
    func testLostUploadIsRepeated() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20)
        a.sync()
        let old = store.values
        a.play(coins: 600, wave: 21); a.sync()
        store.values = old
        XCTAssertEqual(a.sync(), .uploaded)
        XCTAssertEqual(try inCloud(store).coins, 600)
    }

    /// Вышли из iCloud и вошли в другой: чужое сохранение — вопрос
    func testAnotherAccountAsks() {
        let mine = Cloud(), a = Device("a", mine, coins: 500, wave: 20)
        a.sync()
        let other = Cloud(), c = Device("c", other, coins: 9, wave: 2)
        c.sync()
        mine.values = other.values
        XCTAssertEqual(a.sync(), .conflict)
        XCTAssertEqual(a.coins, 500)
    }

    func testUnreadableOrNewerCloudIsLeftAlone() throws {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20)
        store.values[CloudSave.saveKey] = Data("мусор".utf8)
        XCTAssertEqual(a.sync(), .unsupported)
        a.sync()
        XCTAssertEqual(store.values[CloudSave.saveKey], Data("мусор".utf8))
        store.values = [:]
        a.sync()
        var newer = try inCloud(store)
        newer.format += 1; newer.rev = "new"
        store.values[CloudSave.saveKey] = try JSONEncoder().encode(newer)
        a.play(coins: 1, wave: 1)
        XCTAssertEqual(a.sync(), .unsupported)
        XCTAssertEqual(a.coins, 1)
        XCTAssertEqual(try inCloud(store).rev, "new")
    }

    /// Сохранение из облака не прочлось — местное на месте
    func testFailedApplyKeepsLocal() {
        let store = Cloud(), a = Device("a", store, coins: 500, wave: 20), b = Device("b", store)
        a.sync()
        b.readable = false
        XCTAssertEqual(b.sync(), .unsupported)
        XCTAssertEqual(b.wave, 1)
        b.readable = true
        XCTAssertEqual(b.sync(), .adopted(restored: true))
    }

    // MARK: Хранилища игры

    /// Отпечаток одного и того же сохранения не меняется от порядка множеств; просмотр рюкзака — не «играли»
    func testDigestIgnoresOrder() throws {
        func save(_ inventory: String, coins: Int = 1) -> CloudSave.Save {
            .init(progress: Data("{\"coins\":\(coins),\"lastSelectedWave\":\(Int.random(in: 1...9))}".utf8), inventory: Data(inventory.utf8), history: Data("{}".utf8))
        }
        let a = CloudSave.digest(save(#"{"locked":["x","y"],"seen":["x"]}"#)), b = CloudSave.digest(save(#"{"seen":[],"locked":["y","x"]}"#))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, CloudSave.digest(save(#"{"locked":["x"],"seen":["x"]}"#)))
        XCTAssertNotEqual(a, CloudSave.digest(save(#"{"locked":["x","y"]}"#, coins: 2)))
    }

    /// Настоящие хранилища: туда и обратно без потерь, испорченное не применяется
    func testGameStoresRoundTrip() throws {
        let progress = ProgressionStore.data, bag = InventoryStore.data, history = RunHistory.stored
        defer { ProgressionStore.data = progress; InventoryStore.data = bag; RunHistory.replace(with: history); ProgressionStore.saveNow() }
        // Окно старому игроку, не закрытое на этом симуляторе, держит сохранение: ответ — в свои настройки, не в настоящие
        let notice = try XCTUnwrap(UserDefaults(suiteName: "cloud_tests_notice"))
        defer { notice.removePersistentDomain(forName: "cloud_tests_notice") }
        LegacyNotice.debugOverride(arguments: ["-demoLegacyNotice"])
        XCTAssertNil(CloudSave.loadGame(), "окно ждёт ответа — сохранение не трогаем")
        LegacyNotice.resolve(reset: false, notice)
        ProgressionStore.data = ProgressionData()
        ProgressionStore.data.coins = 777
        ProgressionStore.data.maxWaveReached = 33
        ProgressionStore.data.enemyKills = ["a": 3]
        InventoryStore.data = InventoryData()
        InventoryStore.data.backpack = [ItemGenerator.random(), ItemGenerator.random()]
        InventoryStore.data.locked = [InventoryStore.data.backpack[0].id]
        RunHistory.replace(with: RunHistory.Stored())
        let saved = try XCTUnwrap(CloudSave.loadGame())
        XCTAssertFalse(saved.isFresh)
        let items = InventoryStore.data.backpack
        ProgressionStore.data = ProgressionData(); InventoryStore.data = InventoryData()
        XCTAssertTrue(try XCTUnwrap(CloudSave.loadGame()).isFresh)

        var broken = saved
        broken.progress = Data("{}".utf8)
        XCTAssertFalse(CloudSave.applyGame(broken), "пустой разбор не выдаёт себя за сохранение")
        XCTAssertEqual(ProgressionStore.data.coins, 0)

        XCTAssertTrue(CloudSave.applyGame(saved))
        XCTAssertEqual(ProgressionStore.data.coins, 777)
        XCTAssertEqual(ProgressionStore.data.enemyKills, ["a": 3])
        XCTAssertEqual(InventoryStore.data.backpack.map(\.id), items.map(\.id))
        XCTAssertEqual(InventoryStore.data.locked, [items[0].id])
        XCTAssertEqual(CloudSave.digest(try XCTUnwrap(CloudSave.loadGame())), CloudSave.digest(saved))
    }
}
