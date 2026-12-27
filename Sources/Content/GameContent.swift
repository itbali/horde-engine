import SpriteKit

/// Содержимое игры — то, что делает её именно этой игрой: враги, боссы, оружие, классы и правила волн.
/// Движок (волны, погоня, стрельба, статусы, лут, прокачка, интерфейс) берёт всё это из пакета
/// `content/*.json`, а не из кода. Зомби-игра — пакет `assets/content/`; другая игра (лесоруб против
/// лесного зверья, колдуны против тьмы) — свой пакет в `skins/<id>/content/` со своими картинками.
///
/// Поведение врагов и боссов собирается из готовых блоков движка (плевок, прыжок, подкоп, взрыв при смерти,
/// призыв…), перечисленных в `content/README.md`. Механика, которой нет среди блоков, — новый код.
///
/// Пакет берётся целиком из первого корня скина, где есть папка `content` (`AssetStore.packData`): файлы содержимого
/// не сливаются, как переводы, и не добираются из базового пакета движка — у другой игры всё своё.
final class GameContent {
    /// Пакет этого запуска (выбирается вместе со скином и не меняется)
    static let current: GameContent = {
        do { return try GameContent(load: { AssetStore.packData($0) }) }
        catch { fatalError("Пакет игры (content/*.json, скин \(Skin.current.id)) не читается: \(error)") }
    }()

    let weapons: [WeaponDef]
    private let weaponIndex: [String: WeaponDef]
    let enemies: [EnemyDef]
    private let enemyIndex: [String: EnemyDef]
    /// Виды врагов в порядке файла (готовые, чтобы `EnemyType.allCases` не собирать на каждом спавне)
    let enemyTypes: [EnemyType]
    let goldenEnemy: EnemyType
    /// Рыки врагов и боссов (`enemies.json` / `bosses.json` → `roars`)
    let enemyRoars: [String]
    let bossRoars: [String]
    /// Все звуки, которые пакет называет по имени (стволы, рыки, особые атаки, механики, `boss_death_<sprite>`):
    /// `SFXManager` читает их заранее, а не посреди боя
    let soundNames: Set<String>
    let bosses: [BossDef]
    private let bossIndex: [String: BossDef]
    let bossRotation: [BossType]
    let miniRotation: [BossType]
    /// Биомы: фоны, препятствия, декор, порядок по волнам
    let biomes: BiomesFile
    /// Порядок карточек в оружейной
    let armoryOrder: [String]
    let startingWeapon: String
    let dailyWeapons: [String]
    /// Навыки-расходники оружейной (id — блок поведения `AbilityType`)
    let skills: [SkillDef]
    /// Апгрейды Арсенала в порядке экрана (id — блок эффекта `UpgradeDef.effects`)
    let upgrades: [UpgradeDef]
    let upgradeIndex: [String: UpgradeDef]
    /// Что выпадает из сундука
    let chestBuffs: [PlayerBuff]
    /// Классы героя в порядке карточек выбора и их развилки
    let classes: [ClassDef]
    private let classIndex: [String: ClassDef]
    let classSpecs: [ClassSpec]
    /// Числа геймдизайна: волны, сложность, монеты, задания, мастерство, дроп, стартовый прогресс (`GameRules`)
    let rules: GameRules
    /// Усиления забега (выбор после босса) в порядке файла
    let perks: [PerkDef]
    private let perkIndex: [String: PerkDef]
    /// Сочетания усилений (`perks.json` → `synergies`)
    let synergies: [SynergyDef]
    /// События между волнами (`events.json`, необязательный файл)
    let events: RunEventsFile?
    /// Погода и время суток (`world.json`, необязательный файл)
    let world: WorldFile?
    /// Задачи, гости и тайники волны (`encounters.json`, необязательный файл)
    let encounters: EncountersFile?
    /// Спутники героя (`companions.json`, необязательный файл)
    let companions: CompanionsFile?
    /// Всё, что показывается окном события: события между волнами и гости — по ним ищутся проклятия в записи забега
    var windows: [RunEventDef] { (events?.events ?? []) + (encounters?.kinds.compactMap(\.event) ?? []) }
    /// Результат эволюции → самое первое оружие цепочки
    let evolutionRoot: [String: String]
    /// Комплекты и шаблоны вещей в порядке файла (`items.json`)
    let equipmentSets: [EquipmentSetDef]
    private let setIndex: [String: EquipmentSetDef]
    let setOffClassMultiplier: Double
    let itemTemplates: [ItemTemplate]
    private let itemIndex: [String: ItemTemplate]

    /// `load` отдаёт байты файла пакета по имени без расширения (в тестах — из любого места)
    init(load: (String) -> Data?) throws {
        func file<T: Decodable>(_ name: String, _ type: T.Type) throws -> T {
            guard let data = load(name) else { throw ContentError.missingFile(name) }
            do { return try JSONDecoder().decode(T.self, from: data) }
            catch { throw ContentError.badFile(name, "\(error)") }
        }
        let weaponsFile = try file("weapons", WeaponsFile.self)
        weapons = weaponsFile.weapons
        weaponIndex = try Self.index(weapons, \.id, "weapons")
        armoryOrder = weaponsFile.armoryOrder ?? weapons.filter { !$0.evolvedOnly }.map(\.id)
        startingWeapon = weaponsFile.starting
        dailyWeapons = weaponsFile.dailyPool ?? weapons.filter { !$0.evolvedOnly && $0.id != weaponsFile.starting }.map(\.id)
        for id in armoryOrder where weaponIndex[id] == nil { throw ContentError.unknownID("weapons.armoryOrder", id) }
        for id in dailyWeapons + [startingWeapon] where weaponIndex[id] == nil { throw ContentError.unknownID("weapons", id) }
        for id in armoryOrder + dailyWeapons + [startingWeapon] where weaponIndex[id]?.evolvedOnly == true {
            throw ContentError.badFile("weapons", "\(id): evolvedOnly — нельзя в starting, armoryOrder и dailyPool")
        }
        evolutionRoot = try WeaponEvolution.roots(weapons)
        // Звук — звук движка или файл пакета (`sfx/<имя>`)
        var soundNames = Set<String>()
        func sound(_ name: String?, _ field: @autoclosure () -> String) throws {
            guard let name else { return }
            soundNames.insert(name)
            guard SFXManager.Sound(rawValue: name) == nil, AssetStore.sfxURL(name) == nil else { return }
            throw ContentError.unknownID(field(), name)
        }
        for w in weapons { try sound(w.sound, "weapons.\(w.id).sound") }

        let enemiesFile = try file("enemies", EnemiesFile.self)
        enemies = enemiesFile.enemies
        enemyIndex = try Self.index(enemies, \.id, "enemies")
        enemyTypes = enemies.map(EnemyType.init(def:))
        guard let golden = enemyIndex[enemiesFile.golden] else { throw ContentError.unknownID("enemies.golden", enemiesFile.golden) }
        goldenEnemy = EnemyType(def: golden)
        enemyRoars = enemiesFile.roars ?? []
        for name in enemyRoars { try sound(name, "enemies.roars") }
        for enemy in enemies {
            try sound(enemy.special?.sound, "enemies.\(enemy.id).special.sound")
            for effect in enemy.onDeath {
                switch effect {
                case .blast(_, _, _, _, _, let name), .split(let name): try sound(name, "enemies.\(enemy.id).onDeath.sound")
                default: break
                }
            }
            if EnemyEmerge.script(style: enemy.emerge) == nil { throw ContentError.unknownID("enemies.\(enemy.id).emerge", enemy.emerge) }
            for case .spawn(let other, _, _) in enemy.onDeath where enemyIndex[other] == nil {
                throw ContentError.unknownID("enemies.\(enemy.id).onDeath", other)
            }
        }

        let bossesFile = try file("bosses", BossesFile.self)
        bosses = bossesFile.bosses
        bossIndex = try Self.index(bosses, \.id, "bosses")
        let enemyIndex = enemyIndex
        bossRoars = bossesFile.roars ?? []
        for name in bossRoars { try sound(name, "bosses.roars") }
        for boss in bosses {
            try boss.resolve { enemyIndex[$0] }
            for name in [boss.summonStyle.sound, boss.shot.sound, boss.area.sound] { try sound(name, "bosses.\(boss.id).sound") }
            for (cue, name) in boss.sounds {
                guard BossDef.soundCues.contains(cue) else { throw ContentError.unknownID("bosses.\(boss.id).sounds", cue) }
                try sound(name, "bosses.\(boss.id).sounds.\(cue)")
            }
            guard let death = BossDeathScript.script(style: boss.death) else { throw ContentError.unknownID("bosses.\(boss.id).death", boss.death) }
            if EnemyEmerge.boss(style: boss.emerge, death: death) == nil { throw ContentError.unknownID("bosses.\(boss.id).emerge", boss.emerge) }
            // Смерть босса — свой файл, если есть (нет — общий `boss_death`)
            soundNames.insert("boss_death_" + boss.sprite)
        }
        self.soundNames = soundNames
        let bossIndex = bossIndex
        func rotation(_ ids: [String], _ field: String) throws -> [BossType] {
            try ids.map { id in
                guard let def = bossIndex[id] else { throw ContentError.unknownID(field, id) }
                return BossType(def: def)
            }
        }
        bossRotation = try rotation(bossesFile.rotation, "bosses.rotation")
        miniRotation = try rotation(bossesFile.miniRotation, "bosses.miniRotation")
        if bossRotation.isEmpty { throw ContentError.badFile("bosses", "ротация больших боссов пуста") }
        if miniRotation.isEmpty { throw ContentError.badFile("bosses", "ротация мини-боссов пуста") }

        biomes = try file("biomes", BiomesFile.self)
        let biomeNames = Set(biomes.biomes.map(\.name))
        for name in biomes.waveOrder + [biomes.daily.survive, biomes.daily.kill, biomes.daily.elites, biomes.daily.boss].compactMap({ $0 })
            where !biomeNames.contains(name) { throw ContentError.unknownID("biomes", name) }
        if biomes.waveOrder.isEmpty { throw ContentError.badFile("biomes", "waveOrder пуст") }
        for biome in biomes.biomes {
            for item in biome.obstacles + biome.props {
                if let field = item.anim?.missing { throw ContentError.badFile("biomes", "\(biome.name).\(item.name): anim без \(field)") }
            }
        }

        skills = try file("skills", SkillsFile.self).skills
        _ = try Self.index(skills, \.id, "skills")
        for skill in skills where AbilityType(rawValue: skill.id) == nil { throw ContentError.unknownID("skills (AbilityType)", skill.id) }

        let upgradesFile = try file("upgrades", UpgradesFile.self)
        upgrades = upgradesFile.upgrades
        upgradeIndex = try Self.index(upgrades, \.id, "upgrades")
        for u in upgrades where !UpgradeDef.effects.contains(u.id) { throw ContentError.unknownID("upgrades (UpgradeDef.effects)", u.id) }
        chestBuffs = try upgradesFile.chestBuffs.map { id in
            guard let buff = PlayerBuff(rawValue: id) else { throw ContentError.unknownID("upgrades.chestBuffs", id) }
            return buff
        }
        if chestBuffs.isEmpty { throw ContentError.badFile("upgrades", "chestBuffs пуст") }

        rules = try file("rules", GameRules.self)
        try rules.validate(skills: Set(skills.map(\.id)))
        if let data = load("rules") { try GameRules.Drops.shape.check(data, file: "rules", field: "drops") }
        let tiers = rules.progression.specTiers

        let perksFile = try file("perks", PerksFile.self)
        perks = perksFile.perks
        perkIndex = try Self.index(perks, \.id, "perks")
        for p in perks where p.maxStacks < 1 { throw ContentError.badFile("perks", "\(p.id): maxStacks < 1") }
        synergies = perksFile.synergies ?? []
        let perkIndex = perkIndex
        try PerkDef.validate(perks, synergies: synergies) { perkIndex[$0] }
        for w in weapons {
            for id in w.evolveNeeds?.perks ?? [] where perkIndex[id] == nil {
                throw ContentError.unknownID("weapons.\(w.id).evolveNeeds.perks", id)
            }
        }
        if load("events") != nil {
            let file = try file("events", RunEventsFile.self)
            let skillIDs = Set(skills.map(\.id))
            try file.validate(perk: { perkIndex[$0] != nil }, enemy: { enemyIndex[$0] != nil }, skill: { skillIDs.contains($0) })
            events = file
        } else {
            events = nil
        }
        if let data = load("world") {
            try WorldFile.shape.check(data, file: "world")
            let file = try file("world", WorldFile.self)
            try file.validate(enemy: { enemyIndex[$0] != nil }, map: { biomeNames.contains($0) })
            world = file
        } else {
            world = nil
        }
        if let data = load("encounters") {
            try EncountersFile.shape.check(data, file: "encounters")
            let file = try file("encounters", EncountersFile.self)
            let minis = Set(bossesFile.miniRotation)
            let skillIDs = Set(skills.map(\.id)), eventIDs = Set(events?.events.map(\.id) ?? [])
            try file.validate(perk: { perkIndex[$0] != nil }, enemy: { enemyIndex[$0] != nil }, skill: { skillIDs.contains($0) },
                              map: { biomeNames.contains($0) }, miniBoss: { minis.contains($0) })
            // Проклятие в записи забега помнит только id окна
            if let same = file.kinds.first(where: { $0.event != nil && eventIDs.contains($0.id) }) { throw ContentError.duplicateID("events и encounters", same.id) }
            encounters = file
        } else {
            encounters = nil
        }
        if let data = load("companions") {
            try CompanionsFile.shape.check(data, file: "companions")
            let file = try file("companions", CompanionsFile.self)
            try file.validate()
            for c in file.companions { try sound(c.shoot?.sound, "companions.\(c.id).shoot.sound") }
            companions = file
        } else {
            companions = nil
        }

        classes = try file("classes", ClassesFile.self).classes
        classIndex = try Self.index(classes, \.id, "classes")
        classSpecs = classes.flatMap(\.specs)
        let specIndex = try Self.index(classSpecs, \.id, "classes.specs")
        for spec in classSpecs {
            if !tiers.contains(spec.tier) {
                throw ContentError.badFile("classes", "\(spec.id): ярус \(spec.tier) — нужен один из rules.progression.specTiers \(tiers)")
            }
            if let parent = spec.parent {
                guard let p = specIndex[parent], p.classID == spec.classID, p.tier < spec.tier else {
                    throw ContentError.unknownID("classes.specs.\(spec.id).parent", parent)
                }
            } else if spec.tier > tiers[0] {
                throw ContentError.badFile("classes", "\(spec.id): ярус \(spec.tier) без parent")
            }
        }
        if let weekly = rules.weeklyRun {
            if let data = load("rules") { try GameRules.WeeklyRun.shape.check(data, file: "rules", field: "weeklyRun") }
            let classIDs = Set(classes.map(\.id)), weaponIDs = Set(weapons.filter { !$0.evolvedOnly }.map(\.id))
            let upgradeIDs = Set(upgrades.map(\.id)), skillIDs = Set(skills.map(\.id))
            try weekly.validate(isClass: { classIDs.contains($0) }, isWeapon: { weaponIDs.contains($0) },
                                isUpgrade: { upgradeIDs.contains($0) }, isSkill: { skillIDs.contains($0) })
        }
        for c in classes {
            if let skill = c.startSkill, !skills.contains(where: { $0.id == skill }) {
                throw ContentError.unknownID("classes.\(c.id).startSkill", skill)
            }
        }
        for skill in skills {
            if let cls = skill.requiredClass, classIndex[cls] == nil { throw ContentError.unknownID("skills.\(skill.id).requiredClass", cls) }
        }

        let itemsFile = try file("items", ItemsFile.self)
        setOffClassMultiplier = itemsFile.offClassMultiplier
        let classIndex = classIndex
        equipmentSets = try itemsFile.sets.map { f in
            if let cls = f.targetClass, classIndex[cls] == nil { throw ContentError.unknownID("items.sets.\(f.id).targetClass", cls) }
            let tiers = try f.bonuses.map { t in
                do { return SetBonusTier(piecesRequired: t.pieces, description: t.description, stats: try ItemStats(named: t.stats)) }
                catch { throw ContentError.badFile("items", "комплект \(f.id): \(error)") }
            }
            return EquipmentSetDef(id: EquipmentSetID(packID: f.id), name: f.name, shortName: f.shortName ?? f.name,
                                   targetClass: f.targetClass, bonuses: tiers)
        }
        setIndex = try Self.index(equipmentSets, \.id.rawValue, "items.sets")
        let setIndex = setIndex
        itemTemplates = try itemsFile.items.map { f in
            if let set = f.set, setIndex[set] == nil { throw ContentError.unknownID("items.\(f.id).set", set) }
            let stats: ItemStats
            do { stats = try ItemStats(named: f.stats ?? [:]) }
            catch { throw ContentError.badFile("items", "\(f.id): \(error)") }
            return ItemTemplate(id: f.id, name: f.name, description: f.description, type: f.type, rarity: f.rarity,
                                baseValue: f.value, stats: stats, set: f.set.map(EquipmentSetID.init(packID:)))
        }
        itemIndex = try Self.index(itemTemplates, \.id, "items")
    }

    func weapon(_ id: String) -> WeaponDef? { weaponIndex[id] }
    func enemy(_ id: String) -> EnemyDef? { enemyIndex[id] }
    func boss(_ id: String) -> BossDef? { bossIndex[id] }
    func playerClass(_ id: String) -> ClassDef? { classIndex[id] }
    func perk(_ id: String) -> PerkDef? { perkIndex[id] }
    func equipmentSet(_ id: String) -> EquipmentSetDef? { setIndex[id] }
    func itemTemplate(_ id: String) -> ItemTemplate? { itemIndex[id] }

    private static func index<T>(_ items: [T], _ id: KeyPath<T, String>, _ file: String) throws -> [String: T] {
        var out: [String: T] = [:]
        for item in items {
            if out[item[keyPath: id]] != nil { throw ContentError.duplicateID(file, item[keyPath: id]) }
            out[item[keyPath: id]] = item
        }
        if out.isEmpty { throw ContentError.badFile(file, "пустой список") }
        return out
    }
}

/// Файл `content/upgrades.json`
struct UpgradesFile: Decodable {
    let upgrades: [UpgradeDef]
    let chestBuffs: [String]
}

/// Файл `content/skills.json`
struct SkillsFile: Decodable {
    let skills: [SkillDef]
}

enum ContentError: Error, CustomStringConvertible {
    case missingFile(String)
    case badFile(String, String)
    case duplicateID(String, String)
    case unknownID(String, String)

    var description: String {
        switch self {
        case .missingFile(let name): return "нет файла content/\(name).json"
        case .badFile(let name, let why): return "content/\(name).json: \(why)"
        case .duplicateID(let file, let id): return "\(file): id «\(id)» повторяется"
        case .unknownID(let field, let id): return "\(field): нет такого id «\(id)»"
        }
    }
}

// MARK: - Общие типы файлов пакета

/// Цвет в пакете: [r, g, b] или [r, g, b, a], доли 0…1
struct ContentColor: Decodable {
    let color: SKColor
    init(from decoder: Decoder) throws {
        let v = try decoder.singleValueContainer().decode([CGFloat].self)
        guard v.count == 3 || v.count == 4 else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "цвет — [r, g, b] или [r, g, b, a]"))
        }
        color = SKColor(red: v[0], green: v[1], blue: v[2], alpha: v.count == 4 ? v[3] : 1)
    }
}

/// Статус, который накладывает удар: вид, длительность, шанс (по умолчанию 1)
struct ContentStatus: Decodable {
    let kind: StatusKind
    let duration: TimeInterval
    var chance: Double = 1

    private enum Keys: String, CodingKey { case kind, duration, chance }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        kind = try c.decode(StatusKind.self, forKey: .kind)
        duration = try c.decode(TimeInterval.self, forKey: .duration)
        chance = try c.decodeIfPresent(Double.self, forKey: .chance) ?? 1
    }
}

extension StatusKind: Decodable {}
