import UIKit
import SpriteKit

/// Корневой контроллер: держит SKView и запускает игровую сцену.
final class GameViewController: UIViewController {

    override func loadView() {
        view = SKView(frame: UIScreen.main.bounds)
    }

    private var didPresent = false

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let skView = view as? SKView else { return }

        skView.ignoresSiblingOrder = true
        // Джойстик держит один палец, навыки/рывок/кнопки жмутся другим
        skView.isMultipleTouchEnabled = true
        #if DEBUG
        // `-demoSync`: отрисовка в главном потоке (поиск подвисаний на телефоне)
        if ProcessInfo.processInfo.arguments.contains("-demoSync") { skView.isAsynchronous = false }
        #endif
        Self.applyFPS(to: skView)
        GameInput.shared.start(in: skView)
    }

    /// Счётчик кадров и узлов: только в отладочной сборке
    static func applyFPS(to view: SKView?) {
        #if DEBUG
        let on = !ProcessInfo.processInfo.arguments.contains("-demoShots")
        #else
        let on = false
        #endif
        view?.showsFPS = on
        view?.showsNodeCount = on
        #if DEBUG
        // `-demoDraws` — сколько отрисовок в кадре (пачки одинаковых текстур)
        view?.showsDrawCount = ProcessInfo.processInfo.arguments.contains("-demoDraws")
        #endif
        // Режим слабого телефона — 30 кадров в секунду (логика и физика считают по реальному времени кадра)
        view?.preferredFramesPerSecond = MetaStore.lowEndMode ? 30 : 120
    }

    // Первую сцену показываем после лейаута — safeAreaInsets уже посчитаны,
    // и HUD/меню корректно отступают от чёлки с индикатором
    /// Реклама: окно согласия ЕС и загрузка роликов — когда окно игры уже на экране (форме нужен контроллер)
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !adsStarted else { return }
        adsStarted = true
        Ads.start(from: self)
        GameCenter.start()
        DailyReminder.checkPermission()
    }
    private var adsStarted = false

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !didPresent, let skView = view as? SKView else { return }
        didPresent = true
        // Старый игрок (сохранение прошлых версий без отметки 2.1) — окно в меню; до первой записи хранилищ.
        // Только у игры, которая его включила (`skin.json` → `legacyNotice`): skin.json хранилищ не трогает
        if Skin.current.legacyNotice { LegacyNotice.checkAtLaunch() }
        #if DEBUG
        LegacyNotice.debugOverride(arguments: ProcessInfo.processInfo.arguments)
        #endif

        #if DEBUG
        // Отладочные запуски (проверка в симуляторе без касаний):
        // `-demoRun <class|hero> [wave]` — сразу забег с заданной волны, герой бегает сам;
        // `-demoArmory <weapons|upgrades|skills>` — Armory; `-demoSettings` — настройки;
        // `-demoCoins N` — положить монеты; `-demoItems N` — N случайных предметов в рюкзак
        let args = ProcessInfo.processInfo.arguments
        func arg(_ key: String, _ offset: Int = 1) -> String? {
            guard let i = args.firstIndex(of: key), i + offset < args.count else { return nil }
            return args[i + offset]
        }
        // `-demoInventoryFile <путь>` — сохранение рюкзака из JSON-файла (проверка пересчёта старых вещей);
        // кладётся до первого обращения к InventoryStore
        if let path = arg("-demoInventoryFile"), let raw = FileManager.default.contents(atPath: path) {
            UserDefaults.standard.set(raw, forKey: "zs_ios_inventory")
        }
        if args.contains("-demoReset") {
            ProgressionStore.resetAll()
            InventoryStore.reset()
        }
        // `-demoBallistics 20` — уровень прокачки урона (замеры баланса на заданной прокачке)
        if let level = arg("-demoBallistics").flatMap(Int.init) { ProgressionStore.data.upgradeLevels["ballistics"] = level }
        // `-demoUpgrades vitality=10,dodge=6` — уровни апгрейдов Armory для замера
        if let list = arg("-demoUpgrades") {
            for pair in list.split(separator: ",") {
                let kv = pair.split(separator: "=")
                if kv.count == 2, let level = Int(kv[1]) { ProgressionStore.data.upgradeLevels[String(kv[0])] = level }
            }
        }
        // `-demoBackpack gloves_engineer:1.15,helmet_09` — положить в рюкзак шаблоны (через «:» — качество)
        if let list = arg("-demoBackpack") {
            for entry in list.split(separator: ",") {
                let parts = entry.split(separator: ":")
                guard let t = ItemTemplate.named(String(parts[0])) else { continue }
                let m = parts.count > 1 ? Double(parts[1]) ?? 1 : 1
                InventoryStore.data.backpack.append(ItemGenerator.make(from: t, modifier: m))
            }
        }
        // `-demoBackpack helmet_05,armor_03` — рюкзак ровно из этих шаблонов (проверка сетов в инвентаре)
        if let list = arg("-demoBackpack") {
            InventoryStore.data.backpack = list.split(separator: ",").compactMap { ItemTemplate.named(String($0)) }
                .map { ItemGenerator.make(from: $0, modifier: 1) }
        }
        // `-demoGear helmet_05,armor_03` — надеть шаблоны без разброса качества (модификатор 1)
        if let list = arg("-demoGear") {
            for id in list.split(separator: ",") {
                guard let t = ItemTemplate.named(String(id)) else { print("demoGear: нет шаблона \(id)"); continue }
                InventoryStore.data.equipment[t.type] = ItemGenerator.make(from: t, modifier: 1)
            }
        }
        if args.contains("-demoShowcase") {
            // Сохранение, похожее на скриншоты 2.0.1 (IMG_0311–0318): класс с навыком на старте (у первой игры — инженер),
            // волна 102, 7353 монеты, прокачка как на экранах Armory, 7 первых стволов оружейной, 18 вещей в рюкзаке
            let pack = GameContent.current
            let weapons = WeaponType.armoryOrder.prefix(7).map(\.rawValue)
            var d = ProgressionData()
            d.coins = 7353
            d.maxWaveReached = 102
            d.lastSelectedWave = 102
            d.totalKills = 21543
            d.selectedClass = (pack.classes.first { $0.startSkill != nil } ?? pack.classes.first)?.id
            d.classSelected = true
            d.tutorialComplete = true
            d.upgradeLevels = ["vitality": 10, "agility": 5, "endurance": 5, "magnetism": 5, "greed": 10,
                               "dodge": 9, "ballistics": 22, "trigger_happy": 8, "sleight_hand": 5, "deep_pockets": 5,
                               "crit_damage": 10, "crit_chance": 5]
            d.activeSkillCounts = ["medkit": 6, "grenade": 9, "turret": 3]
            d.skillLoadout = ["turret", "grenade", "medkit"]
            d.unlockedWeapons = weapons
            d.weaponLoadout = [weapons[min(3, weapons.count - 1)]]
            ProgressionStore.data = d
            InventoryStore.reset()
            for type in ItemType.allCases {
                if let template = ItemTemplate.all.first(where: { $0.type == type && $0.rarity == (type == .armor || type == .weaponMod ? .legendary : .set) }) {
                    InventoryStore.data.equipment[type] = ItemGenerator.make(from: template, modifier: 1.1)
                }
            }
            for _ in 0..<18 { InventoryStore.add(ItemGenerator.random(allowed: [.common, .magic])) }
        }
        // `-demoTester` (вместе с `-demoNoSave`): всё открыто поверх настоящего сохранения, в памяти —
        // миллион монет, волны до 150, все стволы, навыки по 99, 10 вещей в рюкзаке
        // Коллекция: найденное до неё (рюкзак, надетое) — найдено; до тестовых вещей
        InventoryStore.seedCollection()
        if args.contains("-demoTester") {
            var d = ProgressionStore.data
            d.coins = 1_000_000
            d.maxWaveReached = max(d.maxWaveReached, 150)
            d.tutorialComplete = true
            d.unlockedWeapons = WeaponType.allCases.filter { !$0.def.evolvedOnly }.map(\.rawValue)
            for ability in AbilityType.allCases { d.activeSkillCounts[ability.rawValue] = 99 }
            ProgressionStore.data = d
            for _ in 0..<10 { InventoryStore.add(ItemGenerator.random(allowed: [.magic, .rare, .legendary])) }
        }
        // `-demoMeta` — заполненный долгий прогресс (мастерство, серия, задания недели, половина коллекции,
        // волна 100 — кнопка престижа) для проверки экранов
        // `-demoMaxWave N` — дальняя волна N (бестиарий: знакомы виды до этой волны) и немного убийств
        if let i = args.firstIndex(of: "-demoMaxWave"), i + 1 < args.count, let wave = Int(args[i + 1]) {
            var d = ProgressionStore.data
            d.maxWaveReached = wave
            d.bestiarySeen = []
            // Первые четыре вида по волне появления и первый большой босс (у первой игры — ходячий, бегун, танк, стайный, громила)
            let early = EnemyType.allCases.filter { !$0.isSummonOnly }.sorted { $0.unlockWave < $1.unlockWave }.prefix(4)
            d.enemyKills = Dictionary(uniqueKeysWithValues: zip(early.map(\.rawValue), [1840, 512, 97, 1203]))
            d.enemyKills[Bestiary.Entry.boss(BossType.rotation[0]).id] = 3
            ProgressionStore.data = d
        }
        if args.contains("-demoMeta") {
            var d = ProgressionStore.data
            d.maxWaveReached = max(d.maxWaveReached, 100)
            d.selectedClass = d.selectedClass ?? PlayerClass.allCases.first?.rawValue
            d.classSelected = true
            if let cls = d.selectedClass { d.classKills[cls] = 1200 }
            // Мастерство трёх стволов: стартовый, второй и последний в оружейной
            let order = WeaponType.armoryOrder.map(\.rawValue)
            d.weaponKills = Dictionary(zip([order.first, order.dropFirst().first, order.last].compactMap { $0 }, [400, 2100, 9500]),
                                       uniquingKeysWith: max)
            d.dailyStreak = 3
            d.dailyClaimed = DailyChallenge.dayKey(Date().addingTimeInterval(-86_400))
            let week = WeeklyTasks.weekKey(Date())
            for (i, task) in WeeklyTasks.tasks(week: week).enumerated() {
                WeeklyTasks.record(task.kind, amount: i == 0 ? task.goal : task.goal / (i + 1), state: &d.weekly, week: week)
            }
            for template in ItemTemplate.all where template.id.hash % 2 == 0 { _ = Collection.find(template.id, data: &d) }
            if let set = EquipmentSetID.allCases.first { for id in Collection.pieces(of: set) { _ = Collection.find(id, data: &d) } }
            ProgressionStore.data = d
        }
        if let coins = arg("-demoCoins").flatMap(Int.init) { ProgressionStore.data.coins = coins }
        // Развитие класса: `-demoClass engineer`, `-demoSpecs mechanic,fortifier`, `-demoSkillLevels trap_mine=2`
        if let name = arg("-demoClass"), PlayerClass(rawValue: name) != nil {
            ProgressionStore.data.selectedClass = name
            ProgressionStore.data.classSelected = true
        }
        // `-demoAim marker,lock,nearest` — настройки вкладки AIM (снимки; сохраняются, как из настроек)
        if let list = arg("-demoAim")?.split(separator: ",").map(String.init) {
            MetaStore.aimMarker = list.contains("marker")
            MetaStore.aimLock = list.contains("lock")
            MetaStore.aimPriority = list.compactMap(MetaStore.AimPriority.init(rawValue:)).first ?? .bosses
        }
        if let list = arg("-demoSpecs") {
            for spec in list.split(separator: ",").compactMap({ ClassSpecs.named(String($0)) }) {
                // Ключ как в `ClassSpecs`: у 100-й — по ветке («soldier_100_assault»)
                ProgressionStore.data.specChoices[ClassSpecs.storageKey(for: spec)] = spec.id
            }
        }
        if let list = arg("-demoSkillLevels") {
            for pair in list.split(separator: ",") {
                let kv = pair.split(separator: "=")
                if kv.count == 2, let level = Int(kv[1]) { ProgressionStore.data.skillLevels[String(kv[0])] = level }
            }
        }
        // `-demoWeapon flamethrower` — единственный ствол (`sniper,shotgun,…` — лоадаут до 4);
        // `-demoSkills airstrike,emp` — навыки по 99 штук
        // `-demoCompanion firefly:7` — спутник этого уровня с героем
        if let ask = arg("-demoCompanion")?.split(separator: ":"), let def = Companions.all.first(where: { $0.id == String(ask[0]) }) {
            let level = ask.count > 1 ? Int(ask[1]) ?? 1 : 1
            ProgressionStore.data.companions[def.id] = Companions.kills(for: level)
            ProgressionStore.data.companion = def.id
        }
        let demoWeapons = (arg("-demoWeapon") ?? "").split(separator: ",").map(String.init)
            .filter { WeaponType(rawValue: $0) != nil }
        if !demoWeapons.isEmpty {
            for weapon in demoWeapons where !ProgressionStore.data.unlockedWeapons.contains(weapon) {
                ProgressionStore.data.unlockedWeapons.append(weapon)
            }
            ProgressionStore.data.weaponLoadout = Array(demoWeapons.prefix(4))
        }
        if let skills = arg("-demoSkills")?.split(separator: ",").map(String.init) {
            ProgressionStore.data.skillLoadout = Array(skills.prefix(4))
            for id in skills { ProgressionStore.data.activeSkillCounts[id] = 99 }
        }
        if let count = arg("-demoItems").flatMap(Int.init) {
            for _ in 0..<count { InventoryStore.add(ItemGenerator.random()) }
        }
        if args.contains("-demoRun") {
            // Как на экране загрузки (его демо пропускает): звуки готовятся заранее, иначе первый
            // выстрел ждёт создания всех плееров ~0,4 с и портит замеры
            _ = SFXManager.shared
            if let name = arg("-demoRun"), let playerClass = PlayerClass(rawValue: name) {
                ProgressionStore.data.selectedClass = playerClass.rawValue
                ProgressionStore.data.classSelected = true
            } else if arg("-demoRun") == "hero" {
                // Базовый герой без класса (как до первого босса)
                ProgressionStore.data.selectedClass = nil
                ProgressionStore.data.classSelected = false
            }
            let wave = arg("-demoRun", 2).flatMap(Int.init) ?? ProgressionStore.data.maxWaveReached
            let scene = GameScene(size: skView.bounds.size, startWave: wave)
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            BenchDriver.shared.drive(skView)
            return
        }
        if args.contains("-demoArmory") {
            let scene = ArmoryScene(size: skView.bounds.size)
            scene.initialTab = arg("-demoArmory") ?? "weapons"
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            return
        }
        // `-demoDailyRun [survive|kill|elites|boss]` — сразу забег испытания дня (с видом задачи — проверка)
        if args.contains("-demoDailyRun") {
            var daily = DailyChallenge.today
            let goal: DailyChallenge.Goal?
            switch arg("-demoDailyRun") {
            case "survive": goal = .survive(waves: GameRules.current.daily.surviveWaves)
            case "kill": goal = .kill(count: DailyChallenge.killTarget(wave: daily.startWave, rule: daily.rule,
                                                                       seconds: DailyChallenge.killSeconds),
                                      seconds: DailyChallenge.killSeconds)
            case "elites": goal = .elites(count: GameRules.current.daily.elites.min)
            case "boss": goal = .boss(DailyChallenge.bossOfDay(startWave: daily.startWave))
            default: goal = nil
            }
            if let goal {
                daily = DailyChallenge(day: daily.day, weapon: daily.weapon, rule: daily.rule, startWave: daily.startWave, goal: goal)
            }
            let scene = GameScene(size: skView.bounds.size, startWave: daily.startWave, daily: daily)
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            return
        }
        // `-demoWeeklyRun [2026-W52]` — сразу забег недели (этой или названной)
        if args.contains("-demoWeeklyRun"), let rules = GameRules.current.weeklyRun {
            let week = arg("-demoWeeklyRun").flatMap { $0.contains("-W") ? $0 : nil } ?? WeeklyRun.weekKey()
            let scene = GameScene(size: skView.bounds.size, weekly: .forWeek(week, rules: rules))
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            BenchDriver.shared.drive(skView)
            return
        }
        // `-demoRecords` / `-demoTasks` / `-demoCollection` — страницы меню; `-demoMenu` — меню без загрузки
        // (с `-demoDaily` — окно испытания, с `-demoWeekly` — окно забега недели)
        if ["-demoRecords", "-demoTasks", "-demoCollection", "-demoMenu"].contains(where: args.contains) {
            let size = skView.bounds.size
            let scene: SKScene = args.contains("-demoRecords") ? RecordsScene(size: size)
                : args.contains("-demoTasks") ? TasksScene(size: size)
                : args.contains("-demoCollection") ? CollectionScene(size: size) : MenuScene(size: size)
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            return
        }
        if args.contains("-demoSettings") {
            let scene = SettingsScene(size: skView.bounds.size)
            scene.scaleMode = .resizeFill
            skView.presentScene(scene)
            return
        }
        #endif

        InventoryStore.seedCollection()
        let loading = LoadingScene(size: skView.bounds.size)
        loading.scaleMode = .resizeFill
        skView.presentScene(loading)
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
}
