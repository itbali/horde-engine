import CryptoKit
import UIKit

/// Хранилище «ключ — данные», общее для устройств игрока: iCloud (`NSUbiquitousKeyValueStore`) или запись для тестов
protocol CloudStore: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ data: Data?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: CloudStore {}

/// Сохранение в iCloud (`skin.json` → `cloudSave`): прогресс, рюкзак, рекорды и просмотренные комиксы.
///
/// Главное правило — прогресс не теряется. Каждая отправка получает номер (`rev`) и помнит, из каких номеров выросла
/// (`ancestors`). Облако заменяется, только если местное сохранение — его продолжение; местное заменяется само, только
/// если облако — его продолжение и на устройстве с тех пор не играли. Во всех остальных случаях решает игрок в окне
/// (`CloudConflictOverlay`), а отвергнутое сохранение остаётся на устройстве запасной копией (`backups`).
/// NEW GAME начинает новую цепочку номеров: чужое сохранение в облаке молча не стирается, а другое устройство не
/// примет пустое сохранение за продолжение своего.
/// Местное заменяется только в меню. Нет iCloud, входа или сети — всё работает как без этой службы
final class CloudSave {
    static let shared: CloudSave? = make()

    /// Содержимое сохранения
    struct Save {
        var progress: Data
        var inventory: Data
        var history: Data
        var comics: [String] = []
        var wave = 1
        var coins = 0
        var kills = 0
        var prestige = 0
        /// Последний забег; nil — ещё не играли
        var playedAt: Date?
        /// Новая игра: терять нечего
        var isFresh = false
    }

    struct Snapshot: Codable {
        static let format = 1
        var format = Snapshot.format
        var rev: String
        var ancestors: [String]
        /// Устройства, чей прогресс здесь есть
        var owners: [String]
        /// «iPhone», «iPad» — без имени устройства
        var device: String
        var savedAt: Date
        var playedAt: Date?
        var wave: Int
        var coins: Int
        var kills: Int
        var prestige: Int
        var progress: Data
        var inventory: Data
        var history: Data
        var comics: [String]

        var save: Save {
            Save(progress: progress, inventory: inventory, history: history, comics: comics, wave: wave, coins: coins,
                 kills: kills, prestige: prestige, playedAt: playedAt)
        }
    }

    /// Что это устройство знает о своей связи с облаком
    struct Link: Codable {
        var deviceID = UUID().uuidString
        /// Номер, на котором местное и облачное сохранения совпадали в последний раз
        var base: String?
        var ancestors: [String] = []
        var owners: [String] = []
        /// Отпечаток местного сохранения на тот момент: отличается — с тех пор играли
        var digest: String?
        /// После NEW GAME: облако с чужим прогрессом заменять только по ответу игрока
        var startedOver = false
    }

    enum Outcome: Equatable {
        /// Менять нечего (или облака нет)
        case nothing
        case uploaded
        /// Местное сохранение заменено; `restored` — на чистом устройстве
        case adopted(restored: Bool)
        /// Нужен ответ игрока (`conflict`)
        case conflict
        /// Облако записала более новая версия игры или оно не читается — не трогаем
        case unsupported
    }

    enum Choice { case device, cloud, later }

    static let saveKey = "save"
    /// Прошлое содержимое облака после NEW GAME на этом устройстве
    static let previousKey = "save_previous"
    static let maxBackups = 3
    private static let maxAncestors = 300
    /// Предел iCloud — 1 МБ на всё хранилище
    private static let maxBytes = 450_000

    private let store: CloudStore
    private let defaults: UserDefaults
    private let linkKey: String
    private let load: () -> Save?
    private let apply: (Save) -> Bool
    private let device: String
    private(set) var link: Link { didSet { if let raw = try? JSONEncoder().encode(link) { defaults.set(raw, forKey: linkKey) } } }
    /// Облачное сохранение, про которое ждём ответа
    private(set) var conflict: Snapshot?
    /// «Решить позже» — до следующего запуска облако не трогаем
    private var postponed = false
    /// Облако изменилось, пока игра открыта (меню показывает новое состояние)
    var onExternalChange: (() -> Void)?

    init(store: CloudStore, defaults: UserDefaults = .standard, linkKey: String = "cloud_link", device: String,
         load: @escaping () -> Save?, apply: @escaping (Save) -> Bool) {
        self.store = store
        self.defaults = defaults
        self.linkKey = linkKey
        self.device = device
        self.load = load
        self.apply = apply
        let stored = defaults.data(forKey: linkKey).flatMap { try? JSONDecoder().decode(Link.self, from: $0) }
        link = stored ?? Link()
        if stored == nil, let raw = try? JSONEncoder().encode(link) { defaults.set(raw, forKey: linkKey) }
    }

    /// Местное сохранение — для окна выбора
    var currentSave: Save? { load() }

    // MARK: Сверка

    /// Сверить местное и облачное. `canReplace` — можно ли менять местное сохранение сейчас (только в меню)
    @discardableResult
    func sync(canReplace: Bool) -> Outcome {
        guard !postponed, let save = load() else { return .nothing }
        let cloud: Snapshot
        switch readCloud() {
        case .empty:
            conflict = nil
            // Чистому устройству отправлять нечего: облако могло просто ещё не загрузиться
            guard !save.isFresh else { return .nothing }
            return upload(save, over: nil)
        case .unreadable: return .unsupported
        case .snapshot(let s): cloud = s
        }
        mergeComics(cloud.comics)
        let digest = Self.digest(save)
        let changed = digest != link.digest

        if cloud.rev == link.base {
            conflict = nil
            guard changed else { return .nothing }
            if link.startedOver, cloud.owners.contains(where: { $0 != link.deviceID }) { return ask(cloud) }
            if link.startedOver { store.set(store.data(forKey: Self.saveKey), forKey: Self.previousKey) }
            return upload(save, over: cloud)
        }
        // В облаке — наша же прошлая отправка (новую вытеснила гонка устройств): местное её продолжает
        if link.ancestors.contains(cloud.rev) {
            conflict = nil
            return upload(save, over: cloud)
        }
        // То же содержимое под другим номером — просто связать
        if digest == Self.digest(cloud.save) {
            conflict = nil
            bind(to: cloud, digest: digest)
            return .nothing
        }
        let continues = link.base.map { cloud.ancestors.contains($0) } ?? false
        if !link.startedOver, (!changed && continues) || (save.isFresh && link.base == nil) {
            guard canReplace else { return .nothing }
            guard adopt(cloud, replacing: save) else { return .unsupported }
            return .adopted(restored: save.isFresh)
        }
        return ask(cloud)
    }

    private func ask(_ cloud: Snapshot) -> Outcome {
        conflict = cloud
        return .conflict
    }

    /// Ответ игрока. false — облако успело измениться: сверить и спросить заново
    @discardableResult
    func resolve(_ choice: Choice) -> Bool {
        guard let asked = conflict, let save = load() else { return false }
        if choice == .later {
            postponed = true
            conflict = nil
            Telemetry.cloudAnswered("later")
            return true
        }
        guard case .snapshot(let cloud) = readCloud(), cloud.rev == asked.rev else {
            conflict = nil
            return false
        }
        switch choice {
        case .cloud:
            guard adopt(cloud, replacing: save) else { return false }
            Telemetry.cloudAnswered("cloud")
        case .device:
            backup(cloud.save, from: "cloud")
            // Другим устройствам отвергнутое облако — не предок после NEW GAME: они спросят своего игрока сами
            if !link.startedOver {
                link.ancestors = trimmed(cloud.ancestors + [cloud.rev] + link.ancestors)
                link.owners = Array(Set(link.owners + cloud.owners)).sorted()
            }
            upload(save, over: nil)
            Telemetry.cloudAnswered("device")
        case .later: break
        }
        conflict = nil
        return true
    }

    /// NEW GAME: новая цепочка. Прежний прогресс — в запасную копию
    func willStartOver() {
        guard let save = load() else { return }
        if !save.isFresh { backup(save, from: "device") }
        link.ancestors = []
        link.owners = []
        link.startedOver = true
    }

    // MARK: Запись

    @discardableResult
    private func upload(_ save: Save, over cloud: Snapshot?) -> Outcome {
        var ancestors = link.ancestors
        if !link.startedOver {
            if let base = link.base { ancestors.append(base) }
            if let cloud { ancestors += cloud.ancestors + [cloud.rev] }
        }
        let owners = link.startedOver ? [link.deviceID] : Array(Set(link.owners + (cloud?.owners ?? []) + [link.deviceID])).sorted()
        let snapshot = Snapshot(rev: String(UUID().uuidString.prefix(13)), ancestors: trimmed(ancestors), owners: owners, device: device,
                                savedAt: Date(), playedAt: save.playedAt, wave: save.wave, coins: save.coins, kills: save.kills,
                                prestige: save.prestige, progress: save.progress, inventory: save.inventory, history: save.history,
                                comics: save.comics)
        guard let raw = try? JSONEncoder().encode(snapshot), raw.count <= Self.maxBytes else {
            NSLog("[cloud] сохранение не помещается в iCloud")
            return .nothing
        }
        store.set(raw, forKey: Self.saveKey)
        store.synchronize()
        bind(to: snapshot, digest: Self.digest(save))
        return .uploaded
    }

    private func bind(to snapshot: Snapshot, digest: String) {
        var next = link
        next.base = snapshot.rev
        next.ancestors = snapshot.ancestors
        next.owners = snapshot.owners
        next.digest = digest
        next.startedOver = false
        link = next
    }

    /// Местное сохранение → облачное; прежнее — в запасную копию
    private func adopt(_ cloud: Snapshot, replacing save: Save) -> Bool {
        if !save.isFresh { backup(save, from: "device") }
        guard apply(cloud.save) else { return false }
        conflict = nil
        // Отпечаток — от того, что хранилища прочли: старые поля могли дополниться
        bind(to: cloud, digest: load().map(Self.digest) ?? Self.digest(cloud.save))
        return true
    }

    /// Повтор номера не нужен, хвост длиннее предела — самый старый — отбрасывается
    private func trimmed(_ revs: [String]) -> [String] {
        var seen = Set<String>()
        return Array(revs.reversed().filter { seen.insert($0).inserted }.prefix(Self.maxAncestors).reversed())
    }

    private enum Cloud { case empty, unreadable, snapshot(Snapshot) }

    private func readCloud() -> Cloud {
        guard let raw = store.data(forKey: Self.saveKey) else { return .empty }
        guard let snapshot = try? JSONDecoder().decode(Snapshot.self, from: raw), snapshot.format <= Snapshot.format else { return .unreadable }
        return .snapshot(snapshot)
    }

    private func mergeComics(_ cloud: [String]) {
        let seen = StoryStore.seen
        if !seen.isSuperset(of: cloud) { StoryStore.seen = seen.union(cloud) }
    }

    // MARK: Запасные копии

    struct Backup: Codable {
        let date: Date
        /// device — было на устройстве, cloud — отвергнутое облако
        let from: String
        let wave: Int
        let coins: Int
        let progress: Data
        let inventory: Data
        let history: Data
    }

    private var backupsKey: String { linkKey + "_backups" }

    private(set) var backups: [Backup] {
        get { defaults.data(forKey: backupsKey).flatMap { try? JSONDecoder().decode([Backup].self, from: $0) } ?? [] }
        set { if let raw = try? JSONEncoder().encode(newValue) { defaults.set(raw, forKey: backupsKey) } }
    }

    private func backup(_ save: Save, from: String) {
        let copy = Backup(date: Date(), from: from, wave: save.wave, coins: save.coins, progress: save.progress,
                          inventory: save.inventory, history: save.history)
        backups = Array(([copy] + backups).prefix(Self.maxBackups))
    }

    // MARK: Отпечаток

    /// Поля, которые меняются без игры: просмотр рюкзака, выбор волны в оружейной, пересчёт вещей по новым шаблонам
    private static let ignored: Set<String> = ["seen", "lastSelectedWave", "stats"]

    /// Отпечаток не зависит от порядка: множества и словари пишутся в JSON каждый раз по-разному
    static func digest(_ save: Save) -> String {
        func canonical(_ value: Any) -> String {
            if let dict = value as? [String: Any] {
                return "{" + dict.keys.sorted().filter { !ignored.contains($0) }.map { "\($0):\(canonical(dict[$0]!))" }.joined(separator: ",") + "}"
            }
            if let list = value as? [Any] { return "[" + list.map(canonical).sorted().joined(separator: ",") + "]" }
            return "\(value)"
        }
        let text = [save.progress, save.inventory, save.history].map { raw in
            (try? JSONSerialization.jsonObject(with: raw, options: .fragmentsAllowed)).map(canonical) ?? raw.base64EncodedString()
        }.joined(separator: "|")
        return SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Хранилища игры

extension CloudSave {
    /// Сохранение игры как есть; nil — сейчас его трогать нельзя (полигон, опыты без записи, старое сохранение ждёт ответа)
    static func loadGame() -> Save? {
        guard !ProgressionStore.savingDisabled, !LegacyNotice.pending else { return nil }
        let encoder = JSONEncoder()
        guard let progress = try? encoder.encode(ProgressionStore.data), let inventory = try? encoder.encode(InventoryStore.data),
              let history = try? encoder.encode(RunHistory.stored) else { return nil }
        let data = ProgressionStore.data, bag = InventoryStore.data
        let fresh = data.maxWaveReached <= 1 && data.coins == 0 && data.totalKills == 0 && data.prestige == 0
            && bag.backpack.isEmpty && bag.equipment.isEmpty && RunHistory.stored.runsTotal == 0
        return Save(progress: progress, inventory: inventory, history: history, comics: StoryStore.seen.sorted(),
                    wave: data.maxWaveReached, coins: data.coins, kills: data.totalKills, prestige: data.prestige,
                    playedAt: RunHistory.runs.first?.date, isFresh: fresh)
    }

    /// Записать сохранение в хранилища игры. Разбор терпимый и чужие данные прочёл бы как пустое сохранение —
    /// поэтому сначала сверка с числами снимка: не сошлось — ничего не меняем
    static func applyGame(_ save: Save) -> Bool {
        let decoder = JSONDecoder()
        guard let progress = try? decoder.decode(ProgressionData.self, from: save.progress),
              progress.maxWaveReached == save.wave, progress.coins == save.coins, progress.totalKills == save.kills,
              let inventory = try? decoder.decode(InventoryData.self, from: save.inventory),
              let history = try? decoder.decode(RunHistory.Stored.self, from: save.history) else {
            NSLog("[cloud] сохранение из iCloud не читается — оставлено местное")
            return false
        }
        ProgressionStore.data = progress
        ProgressionStore.saveNow()
        InventoryStore.data = InventoryStore.refreshedStats(inventory)
        RunHistory.replace(with: history)
        // Незаконченный забег — от прежнего прогресса
        RunSaveStore.clear()
        return true
    }

    private static func make() -> CloudSave? {
        guard PlatformConfig.current.cloudSave else { return nil }
        #if DEBUG
        // Отладочная сборка облако игрока не трогает: `-cloudSave` — настоящее, `-demoCloud` — ненастоящее, с чужим сохранением
        if PlatformConfig.hasArgument("-demoCloud") || PlatformConfig.hasArgument("-demoCloudNew") { return demo() }
        guard PlatformConfig.hasArgument("-cloudSave") else { return nil }
        #endif
        return CloudSave(store: NSUbiquitousKeyValueStore.default, device: UIDevice.current.model, load: loadGame, apply: applyGame)
    }

    /// При запуске: слушать облако и отправлять сохранение, когда игра уходит с экрана
    static func start() {
        guard let shared else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: nil, queue: .main) { _ in
            shared.onExternalChange?()
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            shared.sync(canReplace: false)
        }
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    #if DEBUG
    private final class DemoStore: CloudStore {
        var values: [String: Data] = [:]
        func data(forKey key: String) -> Data? { values[key] }
        func set(_ data: Data?, forKey key: String) { values[key] = data }
        func synchronize() -> Bool { true }
    }

    /// `-demoCloud`: в «облаке» лежит сохранение другого устройства; выбор облака только печатается, сохранение не меняется.
    /// `-demoCloudNew` — то же на новом устройстве: облако берётся само
    private static func demo() -> CloudSave? {
        guard var other = loadGame() else { return nil }
        other.wave += 14
        other.coins += 5_200
        other.isFresh = false
        let snapshot = Snapshot(rev: "demo", ancestors: [], owners: ["other"], device: "iPad", savedAt: Date(),
                                playedAt: Date().addingTimeInterval(-86_400 * 2), wave: other.wave, coins: other.coins, kills: other.kills,
                                prestige: other.prestige, progress: Data("{\"coins\":\(other.coins)}".utf8), inventory: other.inventory,
                                history: other.history, comics: [])
        let store = DemoStore()
        store.values[saveKey] = try? JSONEncoder().encode(snapshot)
        let defaults = UserDefaults(suiteName: "demo_cloud") ?? .standard
        defaults.removePersistentDomain(forName: "demo_cloud")
        return CloudSave(store: store, defaults: defaults, device: UIDevice.current.model, load: {
            var save = loadGame()
            save?.isFresh = PlatformConfig.hasArgument("-demoCloudNew")
            return save
        }, apply: { save in
            print("CLOUD demo: взяли бы облако, волна \(save.wave)")
            return true
        })
    }
    #endif
}
