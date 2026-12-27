import SpriteKit

/// Ствол — идентификатор оружия из пакета игры (`content/weapons.json`). Все параметры — в `def`;
/// у зомби-игры это 16 стволов 2.0.1 (`assets/content/weapons.json`). Идентификаторы хранятся в сохранении
/// (`unlockedWeapons`, `weaponLoadout`, `weaponKills`) и называют файлы (`weapons/<id>.webp`).
struct WeaponType: RawRepresentable, Hashable, CaseIterable, CustomStringConvertible {
    let rawValue: String
    /// Описание из пакета; ищется один раз при создании, не на каждом кадре
    let def: WeaponDef

    init?(rawValue: String) {
        guard let def = GameContent.current.weapon(rawValue) else { return nil }
        self.init(def: def)
    }

    init(def: WeaponDef) {
        rawValue = def.id
        self.def = def
    }

    /// Все стволы пакета в порядке файла
    static var allCases: [WeaponType] { GameContent.current.weapons.map(WeaponType.init(def:)) }

    static func == (a: WeaponType, b: WeaponType) -> Bool { a.rawValue == b.rawValue }
    func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }
    var description: String { rawValue }

    typealias Stats = WeaponDef.Stats
    /// Чьё это мастерство и что писать в историю: у эволюции — исходное оружие (его id есть в сохранении)
    var baseID: String { GameContent.current.evolutionRoot[rawValue] ?? rawValue }

    var stats: Stats { def.stats }
    /// Цепная молния: сколько ещё врагов рядом поражает попадание
    var chain: Int { def.chain }
    /// Очередь: сколько выстрелов подряд с короткой паузой, темп в среднем прежний
    var burst: Int { def.burst }
    /// Сколько целей снаряд пробивает насквозь (скрытый параметр, на карточке его нет)
    var pierce: Int { def.pierce }
    /// Порядок карточек в оружейной
    static var armoryOrder: [WeaponType] { GameContent.current.armoryOrder.compactMap(WeaponType.init(rawValue:)) }
    /// Стартовый ствол: открыт с начала, им играют без лоадаута (у зомби-игры — пистолет)
    static var starting: WeaponType { WeaponType(rawValue: GameContent.current.startingWeapon)! }
    /// Стволы испытания дня
    static var dailyPool: [WeaponType] { GameContent.current.dailyWeapons.compactMap(WeaponType.init(rawValue:)) }
    var price: Int { def.price }
    /// Выстрелов в минуту, как на карточке («RPM: 272»)
    var rpm: Int { Int(60.0 / stats.fireInterval) }
    /// Дальность, как её записал пакет (`weapons.json` → `range`), без масштаба мира — для карточек
    var packRange: Int { Int((stats.range / EnemyType.worldScale).rounded()) }
    var title: String { L(def.name) }
    var statusEffect: (kind: StatusKind, chance: Double, duration: TimeInterval)? {
        def.status.map { ($0.kind, $0.chance, $0.duration) }
    }
    /// Доп. шанс полной заморозки при попадании
    var bonusFrozenChance: Double { def.frozenChance }
    /// Звук удара или выстрела: имя файла `sfx/<имя>` (звук движка или пакета)
    var shotSound: String { def.sound }
    /// Иконка в assets/weapons (по умолчанию — id)
    var iconName: String { def.icon }
    /// Покадровый снаряд (`assets/effects`); nil — светящаяся капсула цвета оружия
    var projectileLook: ProjectileLook? { def.look }
}

/// Ствол в пакете игры. Единицы — как в TS-предке 2.0.1: скорость снаряда — px за кадр (×60 ×масштаб мира),
/// дальность и радиус взрыва — px (×масштаб мира), темп — мс между выстрелами
final class WeaponDef: Decodable {
    struct Stats {
        /// Урон одного снаряда
        let damage: Int
        /// Интервал между выстрелами, сек
        let fireInterval: TimeInterval
        /// Размер магазина
        let magazine: Int
        /// Время перезарядки, сек
        let reload: TimeInterval
        /// Скорость снаряда, поинтов/сек
        let projectileSpeed: CGFloat
        /// Дальность полёта снаряда (и радиус автоприцела)
        let range: CGFloat
        /// Снарядов за выстрел (дробовики)
        let pellets: Int
        /// Полный конус разброса в градусах
        let spread: CGFloat
        /// Сколько целей снаряд пробивает насквозь (0 — гаснет на первой)
        let pierce: Int
        /// Радиус взрыва при попадании (0 — без АоЕ)
        let aoeRadius: CGFloat
        /// Цвет программного снаряда
        let color: SKColor
    }

    let id: String
    /// Ключ перевода названия
    let name: String
    let icon: String
    let price: Int
    let pierce: Int
    let chain: Int
    let burst: Int
    let status: ContentStatus?
    let frozenChance: Double
    /// Имя звука: звук движка (`SFXManager.Sound`) или файл пакета `sfx/<имя>.wav|mp3`
    let sound: String
    let look: ProjectileLook?
    /// Оружие ближнего боя (топор, катана, посох): бьёт дугой перед героем на `range`, без снарядов
    let melee: Melee?
    let stats: Stats
    /// Эволюция в забеге (`WeaponEvolution`): во что превращается и что для этого нужно
    let evolvesInto: String?
    let evolveNeeds: EvolveNeeds?
    /// Только результат эволюции: нет в Арсенале, задании дня и сундуках
    let evolvedOnly: Bool
    /// Ключ перевода: описание на карточке эволюции
    let about: String?

    struct EvolveNeeds: Decodable {
        let perks: [String]?
        let wave: Int?
    }

    /// Удар ближнего боя: ширина дуги (градусы); эффект взмаха — `look.effect` (нет кадров — дуга цвета оружия);
    /// `chips` — что летит из задетой цели (щепки, шерсть, искры): цвета и сколько кусочков
    struct Melee: Decodable {
        var arc: CGFloat = 120
        var chips: [SKColor] = []
        var chipCount = 6
        /// Размер нарисованного взмаха (`look.effect`) — доля дальности удара
        var swing: CGFloat = 1.1
        private enum Keys: String, CodingKey { case arc, chips, chipCount, swing }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            arc = try c.decodeIfPresent(CGFloat.self, forKey: .arc) ?? arc
            chips = (try c.decodeIfPresent([ContentColor].self, forKey: .chips) ?? []).map(\.color)
            chipCount = try c.decodeIfPresent(Int.self, forKey: .chipCount) ?? chipCount
            swing = try c.decodeIfPresent(CGFloat.self, forKey: .swing) ?? swing
        }
    }

    private enum Keys: String, CodingKey {
        case id, name, icon, price, pierce, chain, burst, status, frozenChance, sound, look, melee, evolvesInto, evolveNeeds, evolvedOnly, about
        case damage, fireMs, magazine, reload, speed, spread, pellets, range, aoe, color
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? id
        price = try c.decodeIfPresent(Int.self, forKey: .price) ?? 0
        pierce = try c.decodeIfPresent(Int.self, forKey: .pierce) ?? 0
        chain = try c.decodeIfPresent(Int.self, forKey: .chain) ?? 0
        burst = try c.decodeIfPresent(Int.self, forKey: .burst) ?? 1
        status = try c.decodeIfPresent(ContentStatus.self, forKey: .status)
        frozenChance = try c.decodeIfPresent(Double.self, forKey: .frozenChance) ?? 0
        sound = try c.decode(String.self, forKey: .sound)
        look = try c.decodeIfPresent(ProjectileLook.self, forKey: .look)
        melee = try c.decodeIfPresent(Melee.self, forKey: .melee)
        evolvesInto = try c.decodeIfPresent(String.self, forKey: .evolvesInto)
        evolveNeeds = try c.decodeIfPresent(EvolveNeeds.self, forKey: .evolveNeeds)
        evolvedOnly = try c.decodeIfPresent(Bool.self, forKey: .evolvedOnly) ?? false
        about = try c.decodeIfPresent(String.self, forKey: .about)

        let k = EnemyType.worldScale
        stats = Stats(
            damage: try c.decode(Int.self, forKey: .damage),
            fireInterval: try c.decode(Double.self, forKey: .fireMs) / 1000,
            magazine: try c.decode(Int.self, forKey: .magazine),
            reload: try c.decode(TimeInterval.self, forKey: .reload),
            projectileSpeed: (try c.decodeIfPresent(CGFloat.self, forKey: .speed) ?? 0) * 60 * k,
            range: try c.decode(CGFloat.self, forKey: .range) * k,
            pellets: try c.decodeIfPresent(Int.self, forKey: .pellets) ?? 1,
            spread: try c.decodeIfPresent(CGFloat.self, forKey: .spread) ?? 0,
            pierce: pierce,
            aoeRadius: (try c.decodeIfPresent(CGFloat.self, forKey: .aoe) ?? 0) * k,
            color: try c.decode(ContentColor.self, forKey: .color).color
        )
    }
}

/// Файл `content/weapons.json`
struct WeaponsFile: Decodable {
    let weapons: [WeaponDef]
    /// Порядок карточек в оружейной; нет — порядок списка
    let armoryOrder: [String]?
    /// Стартовый ствол
    let starting: String
    /// Стволы испытания дня (по порядку); нет — все, кроме стартового
    let dailyPool: [String]?
}

extension ProjectileLook: Decodable {
    private enum Keys: String, CodingKey { case effect, fly, impact, extent, burnsOut, blast, muzzleFlash, spin, trail }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        self.init(effect: try c.decode(String.self, forKey: .effect))
        fly = try c.decodeIfPresent(String.self, forKey: .fly) ?? fly
        // "impact": null — общие искры, "" — ничего, нет ключа — анимация impact эффекта
        if c.contains(.impact) { impact = try c.decodeNil(forKey: .impact) ? nil : try c.decode(String.self, forKey: .impact) }
        extent = try c.decodeIfPresent(CGFloat.self, forKey: .extent) ?? extent
        burnsOut = try c.decodeIfPresent(Bool.self, forKey: .burnsOut) ?? burnsOut
        if let blast = try c.decodeIfPresent([String].self, forKey: .blast), blast.count == 2 { self.blast = (blast[0], blast[1]) }
        muzzleFlash = try c.decodeIfPresent(Bool.self, forKey: .muzzleFlash) ?? muzzleFlash
        spin = try c.decodeIfPresent(CGFloat.self, forKey: .spin) ?? 0
        trail = try c.decodeIfPresent(Bool.self, forKey: .trail) ?? false
    }
}
