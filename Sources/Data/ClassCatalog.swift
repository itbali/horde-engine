import SpriteKit

/// Класс героя из пакета (`content/classes.json`): название, цвет, кадры, бонусы, перки мастерства, развилки
/// и особые правила. Навыки класса — блоки движка (`SkillDef.requiredClass`, `ClassSkillUpgrade`), их изменения
/// развилками — поля `SkillMod`. У зомби-игры — три класса 2.0.1 (солдат, инженер, экспериментатор).
struct ClassDef: Decodable {
    let id: String
    /// Ключ перевода названия («SOLDIER»)
    let title: String
    /// Папка кадров `characters/<skin>` (по умолчанию id)
    let skin: String
    let ring: SKColor
    /// Строки карточки выбора — ключи перевода
    let card: [String]
    let passive: Passive
    let perks: [Perk]
    let specs: [ClassSpec]
    /// Навык, который класс получает при выборе (инженер — турель, 2.0.1/TS)
    let startSkill: String?
    /// Прочность стены (Barricade) — множитель
    let barricadeMult: CGFloat
    /// Длительность баффов сундука — множитель
    let buffDurationMult: Double
    /// Стимулятор (`stimulation_vial`), с
    let stimSeconds: TimeInterval

    /// Бонусы класса к статам героя (`PlayerStatsBuilder`)
    struct Passive: Decodable {
        var maxHp: CGFloat = 0
        var armor: CGFloat = 0
        var damage: CGFloat = 0
        var magazine: CGFloat = 0
        var speedMult: CGFloat = 1
        var pickupMult: CGFloat = 1
        var minionDurationMult: CGFloat = 1
        var statusDurationMult: CGFloat = 1
        var regen: CGFloat = 0

        private enum Keys: String, CodingKey {
            case maxHp, armor, damage, magazine, speedMult, pickupMult, minionDurationMult, statusDurationMult, regen
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            func v(_ k: Keys, _ d: CGFloat) throws -> CGFloat { try c.decodeIfPresent(CGFloat.self, forKey: k) ?? d }
            maxHp = try v(.maxHp, 0); armor = try v(.armor, 0); damage = try v(.damage, 0); magazine = try v(.magazine, 0)
            speedMult = try v(.speedMult, 1); pickupMult = try v(.pickupMult, 1)
            minionDurationMult = try v(.minionDurationMult, 1); statusDurationMult = try v(.statusDurationMult, 1)
            regen = try v(.regen, 0)
        }
    }

    /// Перк мастерства класса: с уровня `level` действует `effect`
    struct Perk: Decodable {
        let level: Int
        /// Ключи перевода
        let title: String
        let details: String
        /// Изменение статов — общий блок с усилениями забега (`StatEffect`)
        let effect: StatEffect
    }

    private enum Keys: String, CodingKey {
        case id, title, skin, ring, card, passive, perks, specs, startSkill, barricadeMult, buffDurationMult, stimSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        skin = try c.decodeIfPresent(String.self, forKey: .skin) ?? id
        ring = try c.decode(ContentColor.self, forKey: .ring).color
        card = try c.decodeIfPresent([String].self, forKey: .card) ?? []
        passive = try c.decode(Passive.self, forKey: .passive)
        perks = try c.decodeIfPresent([Perk].self, forKey: .perks) ?? []
        let id = id
        specs = try (c.decodeIfPresent([SpecFile].self, forKey: .specs) ?? []).map { $0.spec(classID: id) }
        startSkill = try c.decodeIfPresent(String.self, forKey: .startSkill)
        barricadeMult = try c.decodeIfPresent(CGFloat.self, forKey: .barricadeMult) ?? 1
        buffDurationMult = try c.decodeIfPresent(Double.self, forKey: .buffDurationMult) ?? 1
        stimSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .stimSeconds) ?? 8
    }

    /// Развилка в файле: класс — тот, внутри которого она описана
    private struct SpecFile: Decodable {
        let id: String
        let tier: Int
        let parent: String?
        let name: String
        let description: String
        let stats: ItemStats
        let skillNote: String
        let skill: SkillMod

        private enum Keys: String, CodingKey { case id, tier, parent, name, description, stats, skillNote, skill }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id)
            tier = try c.decode(Int.self, forKey: .tier)
            parent = try c.decodeIfPresent(String.self, forKey: .parent)
            name = try c.decode(String.self, forKey: .name)
            description = try c.decode(String.self, forKey: .description)
            let raw = try c.decodeIfPresent([String: Double].self, forKey: .stats) ?? [:]
            stats = try ItemStats(named: raw)
            skillNote = try c.decodeIfPresent(String.self, forKey: .skillNote) ?? ""
            skill = try c.decodeIfPresent(SkillMod.self, forKey: .skill) ?? SkillMod()
        }

        func spec(classID: String) -> ClassSpec {
            ClassSpec(id: id, classID: classID, tier: tier, parent: parent, name: name, description: description,
                      stats: stats, skillNote: skillNote, skill: skill)
        }
    }
}

/// Файл `content/classes.json`
struct ClassesFile: Decodable {
    let classes: [ClassDef]
}

extension ItemStats {
    /// Статы по именам полей (`ItemStats.fields`): `{"armor": 20, "maxHp": 50}`; незнакомое имя — ошибка пакета
    init(named values: [String: Double]) throws {
        self.init()
        for (key, value) in values {
            guard let field = ItemStats.fields.first(where: { $0.key == key }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "нет стата «\(key)»"))
            }
            self[keyPath: field.path] = value
        }
    }
}

extension SkillMod: Decodable {
    private enum Keys: String, CodingKey {
        case slamRadius, slamDamage, slamReload, slamFrenzy, slamExpose, slamGuard, slamAftershock, slamExecute
        case mineDamage, mineRearm, mineFreeze, mineCluster, wallDurability, wallRepair, wallSpikes, wallHeal, wallTurret
        case cloudSlow, cloudHeal, cloudFollow, cloudExpose, cloudFrenzy, cloudGuard
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        // Незнакомое поле — опечатка в пакете: молча не сработало бы
        if let unknown = try? decoder.container(keyedBy: AnyCodingKey.self).allKeys.first(where: { Keys(stringValue: $0.stringValue) == nil }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "нет поля SkillMod «\(unknown.stringValue)»"))
        }
        self.init()
        func f(_ k: Keys) throws -> CGFloat { try c.decodeIfPresent(CGFloat.self, forKey: k) ?? 0 }
        func b(_ k: Keys) throws -> Bool { try c.decodeIfPresent(Bool.self, forKey: k) ?? false }
        func i(_ k: Keys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: k) ?? 0 }
        slamRadius = try f(.slamRadius); slamDamage = try f(.slamDamage); slamReload = try b(.slamReload)
        slamFrenzy = TimeInterval(try f(.slamFrenzy)); slamExpose = try f(.slamExpose); slamGuard = TimeInterval(try f(.slamGuard))
        slamAftershock = try b(.slamAftershock); slamExecute = try f(.slamExecute)
        mineDamage = try f(.mineDamage); mineRearm = try i(.mineRearm); mineFreeze = TimeInterval(try f(.mineFreeze))
        mineCluster = try i(.mineCluster); wallDurability = try f(.wallDurability); wallRepair = try f(.wallRepair)
        wallSpikes = try b(.wallSpikes); wallHeal = try b(.wallHeal); wallTurret = try b(.wallTurret)
        cloudSlow = try b(.cloudSlow); cloudHeal = try f(.cloudHeal); cloudFollow = try b(.cloudFollow)
        cloudExpose = try f(.cloudExpose); cloudFrenzy = try b(.cloudFrenzy); cloudGuard = try b(.cloudGuard)
    }
}
